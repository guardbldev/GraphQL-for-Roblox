--!strict
--[[
	BloxQL.Execution.DataLoader
	Request-scoped batching, duplicate key coalescing, and TTL-aware cache.
]]

export type DataLoaderOptions = {
	CacheEnabled: boolean?,
	CacheTTL: number?,
	MaxBatchSize: number?,
	CacheKeyFn: ((key: any) -> any)?,
}

export type DataLoader = {
	Load: (self: DataLoader, key: any) -> any,
	LoadMany: (self: DataLoader, keys: { any }) -> { any },
	Prime: (self: DataLoader, key: any, value: any) -> DataLoader,
	Clear: (self: DataLoader, key: any) -> DataLoader,
	ClearAll: (self: DataLoader) -> DataLoader,
	Dispatch: (self: DataLoader) -> (),
	GetStats: (self: DataLoader) -> { BatchCalls: number, CacheHits: number, QueuedKeys: number },
}

type QueueEntry = {
	Key: any,
	CacheKey: any,
	Waiters: { thread },
}

local DataLoaderModule = {}
DataLoaderModule.__index = DataLoaderModule

local NIL_SENTINEL = newproxy(false)

function DataLoaderModule.new(batchFn: (keys: { any }) -> { [any]: any }, options: DataLoaderOptions?): DataLoader
	assert(type(batchFn) == "function", "DataLoader requires a batchFunction")
	local opts = options or {}

	local self = setmetatable({
		_batchFn = batchFn,
		_cacheEnabled = if opts.CacheEnabled ~= nil then opts.CacheEnabled else true,
		_cacheTTL = opts.CacheTTL,
		_maxBatchSize = opts.MaxBatchSize or 100,
		_cacheKeyFn = opts.CacheKeyFn,
		_cache = {} :: { [any]: { Value: any, ExpiresAt: number? } },
		_queue = {} :: { QueueEntry },
		_queueByCacheKey = {} :: { [any]: QueueEntry },
		_scheduled = false,
		_stats = {
			BatchCalls = 0,
			CacheHits = 0,
			QueuedKeys = 0,
		},
	}, DataLoaderModule)

	return (self :: any) :: DataLoader
end

function DataLoaderModule:_getCacheKey(key: any): any
	if self._cacheKeyFn then
		return self._cacheKeyFn(key)
	end
	return key
end

function DataLoaderModule:_getCached(cacheKey: any): (boolean, any)
	if not self._cacheEnabled then
		return false, nil
	end
	local entry = self._cache[cacheKey]
	if not entry then
		return false, nil
	end
	if entry.ExpiresAt ~= nil and os.clock() > entry.ExpiresAt then
		self._cache[cacheKey] = nil
		return false, nil
	end
	local val = if entry.Value == NIL_SENTINEL then nil else entry.Value
	return true, val
end

function DataLoaderModule:_setCached(cacheKey: any, value: any)
	if not self._cacheEnabled then
		return
	end
	local expiresAt: number? = nil
	if self._cacheTTL and self._cacheTTL > 0 then
		expiresAt = os.clock() + self._cacheTTL
	end
	self._cache[cacheKey] = {
		Value = if value == nil then NIL_SENTINEL else value,
		ExpiresAt = expiresAt,
	}
end

function DataLoaderModule:_executeBatch(entries: { QueueEntry })
	if #entries == 0 then
		return
	end

	local keys: { any } = table.create(#entries)
	for i, entry in ipairs(entries) do
		keys[i] = entry.Key
	end

	self._stats.BatchCalls += 1
	local ok, results = pcall(self._batchFn, keys)

	if not ok then
		for _, entry in ipairs(entries) do
			for _, waiter in ipairs(entry.Waiters) do
				task.spawn(waiter, false, results)
			end
		end
		return
	end

	local mapResults = if type(results) == "table" then results else {}
	local isArray = #mapResults == #entries and #entries > 0

	for idx, entry in ipairs(entries) do
		local resolved: any
		if mapResults[entry.Key] ~= nil then
			resolved = mapResults[entry.Key]
		elseif mapResults[entry.CacheKey] ~= nil then
			resolved = mapResults[entry.CacheKey]
		elseif isArray then
			resolved = mapResults[idx]
		else
			resolved = nil
		end

		self:_setCached(entry.CacheKey, resolved)
		for _, waiter in ipairs(entry.Waiters) do
			task.spawn(waiter, true, resolved)
		end
	end
end

function DataLoaderModule:Dispatch()
	self._scheduled = false
	local queue = self._queue
	if #queue == 0 then
		return
	end

	self._queue = {}
	self._queueByCacheKey = {}

	local maxSize = self._maxBatchSize
	local total = #queue
	local startIdx = 1
	while startIdx <= total do
		local endIdx = math.min(startIdx + maxSize - 1, total)
		local slice: { QueueEntry } = table.create(endIdx - startIdx + 1)
		for i = startIdx, endIdx do
			table.insert(slice, queue[i])
		end
		self:_executeBatch(slice)
		startIdx = endIdx + 1
	end
end

function DataLoaderModule:Load(key: any): any
	assert(key ~= nil, "DataLoader:Load requires a non-nil key")
	local cacheKey = self:_getCacheKey(key)
	local hit, cachedVal = self:_getCached(cacheKey)
	if hit then
		self._stats.CacheHits += 1
		return cachedVal
	end

	local thread = coroutine.running()
	local existing = self._queueByCacheKey[cacheKey]
	if existing then
		table.insert(existing.Waiters, thread)
	else
		local entry: QueueEntry = {
			Key = key,
			CacheKey = cacheKey,
			Waiters = { thread },
		}
		table.insert(self._queue, entry)
		self._queueByCacheKey[cacheKey] = entry
		self._stats.QueuedKeys += 1
	end

	if not self._scheduled then
		self._scheduled = true
		task.defer(function()
			self:Dispatch()
		end)
	end

	local ok, resultOrErr = coroutine.yield()
	if not ok then
		error(resultOrErr)
	end
	return resultOrErr
end

function DataLoaderModule:LoadMany(keys: { any }): { any }
	assert(type(keys) == "table", "DataLoader:LoadMany expects an array of keys")
	local results: { any } = table.create(#keys)
	local missingKeys: { any } = {}
	local missingIndexMap: { [number]: number } = {}
	local seenMissing: { [any]: boolean } = {}

	for i, key in ipairs(keys) do
		local cacheKey = self:_getCacheKey(key)
		local hit, cachedVal = self:_getCached(cacheKey)
		if hit then
			self._stats.CacheHits += 1
			results[i] = cachedVal
		else
			missingIndexMap[i] = i
			if not seenMissing[cacheKey] then
				seenMissing[cacheKey] = true
				table.insert(missingKeys, key)
			end
		end
	end

	if #missingKeys > 0 then
		self._stats.BatchCalls += 1
		local ok, batchRes = pcall(self._batchFn, missingKeys)
		if not ok then
			error(batchRes)
		end
		local mapResults = if type(batchRes) == "table" then batchRes else {}
		local isArray = #mapResults == #missingKeys

		for idx, key in ipairs(missingKeys) do
			local cacheKey = self:_getCacheKey(key)
			local resolved = if mapResults[key] ~= nil then mapResults[key] elseif mapResults[cacheKey] ~= nil then mapResults[cacheKey] elseif isArray then mapResults[idx] else nil
			self:_setCached(cacheKey, resolved)
		end

		for i in pairs(missingIndexMap) do
			local cacheKey = self:_getCacheKey(keys[i])
			local _, val = self:_getCached(cacheKey)
			results[i] = val
		end
	end

	return results
end

function DataLoaderModule:Prime(key: any, value: any): DataLoader
	local cacheKey = self:_getCacheKey(key)
	self:_setCached(cacheKey, value)
	return (self :: any) :: DataLoader
end

function DataLoaderModule:Clear(key: any): DataLoader
	local cacheKey = self:_getCacheKey(key)
	self._cache[cacheKey] = nil
	return (self :: any) :: DataLoader
end

function DataLoaderModule:ClearAll(): DataLoader
	table.clear(self._cache)
	return (self :: any) :: DataLoader
end

function DataLoaderModule:GetStats()
	return {
		BatchCalls = self._stats.BatchCalls,
		CacheHits = self._stats.CacheHits,
		QueuedKeys = self._stats.QueuedKeys,
	}
end

return DataLoaderModule
