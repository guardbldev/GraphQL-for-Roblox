--!strict
--[[
	BloxQL - GraphQL-inspired query framework for Roblox
	Public developer API & default singleton engine.
]]

local Engine = require(script:WaitForChild("Core"):WaitForChild("Engine"))
local Config = require(script:WaitForChild("Config"))
local HTTPAdapter = require(script:WaitForChild("Transport"):WaitForChild("HTTPAdapter"))
local Grammar = require(script:WaitForChild("Parser"):WaitForChild("Grammar"))

local BloxQL = {}
BloxQL.__index = BloxQL
BloxQL.Version = "1.0.0"
BloxQL.Config = Config
BloxQL.Grammar = Grammar
BloxQL.HTTPAdapter = HTTPAdapter

local defaultEngine = Engine.new()

local function unwrapSelf(selfOrArg: any, ...: any): (any, ...any)
	if selfOrArg == BloxQL then
		return defaultEngine, ...
	elseif type(selfOrArg) == "table" and getmetatable(selfOrArg) == BloxQL and (selfOrArg :: any)._engine then
		return (selfOrArg :: any)._engine, ...
	else
		return defaultEngine, selfOrArg, ...
	end
end

function BloxQL.new(configOverrides: { [string]: any }?)
	local self = setmetatable({}, BloxQL)
	self._engine = Engine.new(configOverrides)
	return self
end

function BloxQL:Configure(overrides: { [string]: any })
	local engine, cfg = unwrapSelf(self, overrides)
	return engine:Configure(cfg)
end

function BloxQL:GetConfig()
	local engine = unwrapSelf(self)
	return engine:GetConfig()
end

function BloxQL:CreateObjectType(name: any, definition: any)
	local engine, a, b = unwrapSelf(self, name, definition)
	return engine:CreateObjectType(a, b)
end

function BloxQL:CreateEnumType(name: any, values: any)
	local engine, a, b = unwrapSelf(self, name, values)
	return engine:CreateEnumType(a, b)
end

function BloxQL:CreateInputType(name: any, definition: any)
	local engine, a, b = unwrapSelf(self, name, definition)
	return engine:CreateInputType(a, b)
end

function BloxQL:CreateScalarType(name: any, definition: any)
	local engine, a, b = unwrapSelf(self, name, definition)
	return engine:CreateScalarType(a, b)
end

function BloxQL:RegisterType(typeDefinition: any)
	local engine, a = unwrapSelf(self, typeDefinition)
	return engine:RegisterType(a)
end

function BloxQL:CreateSchema(definition: any)
	local engine, a = unwrapSelf(self, definition)
	return engine:CreateSchema(a)
end

function BloxQL:MergeSchema(definition: any)
	local engine, a = unwrapSelf(self, definition)
	return engine:MergeSchema(a)
end

function BloxQL:ComposeSchemas(schemas: any)
	local engine, a = unwrapSelf(self, schemas)
	return engine:ComposeSchemas(a)
end

function BloxQL:GetType(name: any)
	local engine, a = unwrapSelf(self, name)
	return engine:GetType(a)
end

function BloxQL:GetFields(typeName: any)
	local engine, a = unwrapSelf(self, typeName)
	return engine:GetFields(a)
end

function BloxQL:GetSchema()
	local engine = unwrapSelf(self)
	return engine:GetSchema()
end

function BloxQL:Introspect()
	local engine = unwrapSelf(self)
	return engine:Introspect()
end

function BloxQL:Validate(query: any, variables: any, context: any)
	local engine, a, b, c = unwrapSelf(self, query, variables, context)
	return engine:Validate(a, b, c)
end

function BloxQL:Execute(query: any, variables: any, context: any)
	local engine, a, b, c = unwrapSelf(self, query, variables, context)
	return engine:Execute(a, b, c)
end

function BloxQL:CreateLoader(batchFunction: any, options: any)
	local engine, a, b = unwrapSelf(self, batchFunction, options)
	return engine:CreateLoader(a, b)
end

function BloxQL:FormatQuery(query: any)
	local engine, a = unwrapSelf(self, query)
	return engine:FormatQuery(a)
end

function BloxQL:CreateHTTPAdapter(options: any)
	local engine, a = unwrapSelf(self, options)
	return HTTPAdapter.new(engine, a)
end

function BloxQL:ClearCache()
	local engine = unwrapSelf(self)
	return engine:ClearCache()
end

return BloxQL
