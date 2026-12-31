--!strict
--[[
	BloxQL.Core.Executor
	Coordinates query/mutation execution, optional TTL query caching, timing, and cleanup.
]]

local HttpService = game:GetService("HttpService")

local BloxQLRoot = script.Parent.Parent
local ExecutionFolder = BloxQLRoot:WaitForChild("Execution")
local QueryExecutor = require(ExecutionFolder:WaitForChild("QueryExecutor"))
local MutationExecutor = require(ExecutionFolder:WaitForChild("MutationExecutor"))
local ErrorHandler = require(ExecutionFolder:WaitForChild("ErrorHandler"))

export type ExecutionResponse = {
	Data: any,
	Errors: { ErrorHandler.BloxQLError }?,
	Extensions: {
		ExecutionTimeMs: number,
		Metrics: any?,
		Cached: boolean?,
		RequestId: string?,
	}?,
}

local ExecutorModule = {}
ExecutorModule.__index = ExecutorModule

function ExecutorModule.new()
	local self = setmetatable({
		_cache = {} :: { [string]: { Value: any, ExpiresAt: number } },
	}, ExecutorModule)
	return self
end

function ExecutorModule:ClearCache()
	table.clear(self._cache)
end

local function makeCacheKey(queryString: string?, preparedVars: { [string]: any }?, context: any): string?
	if not queryString then
		return nil
	end
	local okVars, varsJson = pcall(HttpService.JSONEncode, HttpService, preparedVars or {})
	if not okVars then
		return nil
	end
	local uid = if context and context.Player then tostring(context.Player.UserId) else "anon"
	return uid .. ":" .. queryString .. ":" .. varsJson
end

function ExecutorModule:Execute(validationResult: any, schema: any, context: any, config: any, rawQuery: string?, rootValue: any?): ExecutionResponse
	local started = os.clock()

	if not validationResult or not validationResult.Valid or not validationResult.Operation then
		return {
			Data = nil,
			Errors = if validationResult and validationResult.Errors and #validationResult.Errors > 0
				then validationResult.Errors
				else { ErrorHandler.Create("Invalid query.", ErrorHandler.Codes.VALIDATION_ERROR) },
			Extensions = {
				ExecutionTimeMs = (os.clock() - started) * 1000,
				RequestId = if context then context.RequestId else nil,
			},
		}
	end

	local opNode = validationResult.Operation
	local opType = opNode.Operation
	local cacheKey: string? = nil

	if opType == "query" and config and config.EnableQueryCache == true and rawQuery then
		cacheKey = makeCacheKey(rawQuery, validationResult.PreparedVariables, context)
		if cacheKey then
			local entry = self._cache[cacheKey]
			if entry and os.clock() <= entry.ExpiresAt then
				return {
					Data = entry.Value,
					Errors = nil,
					Extensions = {
						ExecutionTimeMs = (os.clock() - started) * 1000,
						Metrics = validationResult.Metrics,
						Cached = true,
						RequestId = if context then context.RequestId else nil,
					},
				}
			elseif entry then
				self._cache[cacheKey] = nil
			end
		end
	end

	local timeoutSec = if config and config.ExecutionTimeoutSeconds then config.ExecutionTimeoutSeconds else 5
	local plan = {
		Operation = opType,
		OperationNode = opNode,
		RootType = validationResult.RootType,
		RootValue = rootValue,
		Schema = schema,
		Fragments = validationResult.Fragments or {},
		VariableDefs = validationResult.VariableDefs or {},
		PreparedVariables = validationResult.PreparedVariables or {},
		Context = context,
		Config = config or {},
		Errors = {} :: { ErrorHandler.BloxQLError },
		Deadline = os.clock() + timeoutSec,
		Aborted = false,
		TimeoutRecorded = false,
	}

	local data: any = nil
	local errors: { ErrorHandler.BloxQLError }
	if opType == "mutation" then
		data, errors = MutationExecutor.Execute(plan)
	else
		data, errors = QueryExecutor.Execute(plan)
	end

	if cacheKey and #errors == 0 and data ~= nil then
		local ttl = if config and config.DefaultCacheTTL then config.DefaultCacheTTL else 5
		if ttl > 0 then
			self._cache[cacheKey] = {
				Value = data,
				ExpiresAt = os.clock() + ttl,
			}
		end
	end

	if context and type(context.Cleanup) == "function" then
		context:Cleanup()
	end

	return {
		Data = data,
		Errors = if #errors > 0 then errors else nil,
		Extensions = {
			ExecutionTimeMs = (os.clock() - started) * 1000,
			Metrics = validationResult.Metrics,
			Cached = false,
			RequestId = if context then context.RequestId else nil,
		},
	}
end

return ExecutorModule
