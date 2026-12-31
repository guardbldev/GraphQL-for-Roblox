--!strict
--[[
	BloxQL.Core.Context
	Execution context carrying Player, Auth, Permissions, Services, Metadata, and request-scoped caches.
]]

local HttpService = game:GetService("HttpService")

export type ExecutionContext = {
	Player: Player?,
	Auth: { [string]: any },
	Permissions: { [string]: boolean },
	Services: { [string]: any },
	Metadata: { [string]: any },
	Data: { [string]: any },
	RequestId: string,
	StartedAt: number,
	IsTrusted: boolean,
	_loaders: { [any]: any },
	_queryCache: { [string]: any },
	HasPermission: (self: ExecutionContext, permission: string) -> boolean,
	HasAllPermissions: (self: ExecutionContext, permissions: { string }) -> boolean,
	RequirePermission: (self: ExecutionContext, permission: string) -> (boolean, string?),
	GetService: (self: ExecutionContext, name: string) -> any?,
	GetLoader: (self: ExecutionContext, key: any, factory: () -> any) -> any,
	Cleanup: (self: ExecutionContext) -> (),
}

local ContextModule = {}
ContextModule.__index = ContextModule

local function normalizePermissions(raw: any): { [string]: boolean }
	local out: { [string]: boolean } = {}
	if type(raw) ~= "table" then
		return out
	end
	-- Support both array {"Admin", "CanEdit"} and map { Admin = true }
	for k, v in pairs(raw) do
		if type(k) == "number" and type(v) == "string" then
			out[v] = true
		elseif type(k) == "string" and v == true then
			out[k] = true
		end
	end
	return out
end

function ContextModule.new(rawContext: { [string]: any }?, options: { IsTrusted: boolean? }?): ExecutionContext
	local raw = if type(rawContext) == "table" then rawContext else {}
	local isTrusted = if options and options.IsTrusted ~= nil then options.IsTrusted else true

	local self: { [string]: any } = setmetatable({}, ContextModule)
	self.Player = if isTrusted then raw.Player else nil
	self.Auth = if isTrusted and type(raw.Auth) == "table" then raw.Auth else {}
	self.Permissions = if isTrusted then normalizePermissions(raw.Permissions) else {}
	self.Services = if isTrusted and type(raw.Services) == "table" then raw.Services else {}
	self.Metadata = if type(raw.Metadata) == "table" then raw.Metadata else {}
	self.Data = if type(raw.Data) == "table" then raw.Data else {}
	self.RequestId = if type(raw.RequestId) == "string" then raw.RequestId else HttpService:GenerateGUID(false)
	self.StartedAt = os.clock()
	self.IsTrusted = isTrusted
	self._loaders = {}
	self._queryCache = {}

	-- Preserve custom trusted keys directly on context (e.g. context.Database, context.CustomFlag)
	if isTrusted then
		for k, v in pairs(raw) do
			if self[k] == nil and k ~= "_loaders" and k ~= "_queryCache" then
				self[k] = v
			end
		end
	end

	return (self :: any) :: ExecutionContext
end

-- Builds a safe server-side context from an untrusted remote/HTTP payload plus server-verified player/auth
function ContextModule.FromTrustedServer(serverContext: { [string]: any }, untrustedMetadata: { [string]: any }?): ExecutionContext
	local ctx = ContextModule.new(serverContext, { IsTrusted = true })
	if type(untrustedMetadata) == "table" then
		for k, v in pairs(untrustedMetadata) do
			if type(k) == "string" and k ~= "Permissions" and k ~= "Auth" and k ~= "IsAdmin" then
				ctx.Metadata[k] = v
			end
		end
	end
	return ctx
end

function ContextModule:HasPermission(permission: string): boolean
	if not self.IsTrusted then
		return false
	end
	if self.Permissions["*"] == true then
		return true
	end
	return self.Permissions[permission] == true
end

function ContextModule:HasAllPermissions(permissions: { string }): boolean
	if not self.IsTrusted then
		return false
	end
	if self.Permissions["*"] == true then
		return true
	end
	for _, perm in ipairs(permissions) do
		if self.Permissions[perm] ~= true then
			return false
		end
	end
	return true
end

function ContextModule:RequirePermission(permission: string): (boolean, string?)
	if self:HasPermission(permission) then
		return true, nil
	end
	return false, string.format("Missing required permission '%s'.", permission)
end

function ContextModule:GetService(name: string): any?
	return self.Services[name]
end

function ContextModule:GetLoader(key: any, factory: () -> any): any
	local existing = self._loaders[key]
	if existing ~= nil then
		return existing
	end
	local created = factory()
	self._loaders[key] = created
	return created
end

function ContextModule:Cleanup()
	for _, loader in pairs(self._loaders) do
		if type(loader) == "table" and type(loader.ClearAll) == "function" then
			loader:ClearAll()
		end
	end
	table.clear(self._loaders)
	table.clear(self._queryCache)
end

return ContextModule
