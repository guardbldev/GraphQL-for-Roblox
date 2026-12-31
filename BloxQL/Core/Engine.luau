--!strict
--[[
	BloxQL.Core.Engine
	Main orchestrator tying together Schema, TypeRegistry, Parser, Validator, Executor, and DataLoader.
]]

local BloxQLRoot = script.Parent.Parent
local Config = require(BloxQLRoot:WaitForChild("Config"))
local TypesFolder = BloxQLRoot:WaitForChild("Types")
local ParserFolder = BloxQLRoot:WaitForChild("Parser")
local ValidationFolder = BloxQLRoot:WaitForChild("Validation")
local ExecutionFolder = BloxQLRoot:WaitForChild("Execution")

local Scalars = require(TypesFolder:WaitForChild("Scalars"))
local ObjectType = require(TypesFolder:WaitForChild("ObjectType"))
local EnumType = require(TypesFolder:WaitForChild("EnumType"))
local InputType = require(TypesFolder:WaitForChild("InputType"))

local Parser = require(ParserFolder:WaitForChild("Parser"))
local AST = require(ParserFolder:WaitForChild("AST"))

local TypeRegistry = require(script.Parent:WaitForChild("TypeRegistry"))
local Schema = require(script.Parent:WaitForChild("Schema"))
local Context = require(script.Parent:WaitForChild("Context"))
local Executor = require(script.Parent:WaitForChild("Executor"))

local Validator = require(ValidationFolder:WaitForChild("Validator"))
local DataLoader = require(ExecutionFolder:WaitForChild("DataLoader"))
local ErrorHandler = require(ExecutionFolder:WaitForChild("ErrorHandler"))

local Engine = {}
Engine.__index = Engine

function Engine.new(configOverrides: { [string]: any }?)
	local registry = TypeRegistry.new()
	local self = setmetatable({
		_config = Config.Merge(configOverrides),
		_registry = registry,
		_schema = Schema.new(registry),
		_executor = Executor.new(),
	}, Engine)
	return self
end

function Engine:Configure(overrides: { [string]: any }): Config.BloxQLConfig
	local merged: { [string]: any } = {}
	for k, v in pairs(self._config :: { [string]: any }) do
		merged[k] = v
	end
	if type(overrides) == "table" then
		for k, v in pairs(overrides) do
			if (Config.Defaults :: { [string]: any })[k] ~= nil then
				merged[k] = v
			end
		end
	end
	self._config = merged :: Config.BloxQLConfig
	return self._config
end

function Engine:GetConfig(): Config.BloxQLConfig
	return self._config
end

function Engine:CreateObjectType(name: string, definition: { [string]: any })
	local objType = ObjectType.new(name, definition)
	self._registry:Register(objType)
	return objType
end

function Engine:CreateEnumType(name: string, values: any)
	local enumType = EnumType.new(name, values)
	self._registry:Register(enumType)
	return enumType
end

function Engine:CreateInputType(name: string, definition: { [string]: any })
	local inputType = InputType.new(name, definition)
	self._registry:Register(inputType)
	return inputType
end

function Engine:CreateScalarType(name: string, definition: { [string]: any }?)
	local scalarType = Scalars.Create(name, definition)
	self._registry:Register(scalarType)
	return scalarType
end

function Engine:RegisterType(typeDefinition: any)
	return self._registry:Register(typeDefinition)
end

function Engine:CreateSchema(definition: { [string]: any })
	self._schema = Schema.new(self._registry, definition)
	self._executor:ClearCache()
	local ok, errs = self._schema:ValidateDefinition()
	if not ok then
		error("Invalid BloxQL schema definition:\n - " .. table.concat(errs, "\n - "))
	end
	return self._schema
end

function Engine:MergeSchema(definition: { [string]: any })
	self._schema:Merge(definition)
	self._executor:ClearCache()
	local ok, errs = self._schema:ValidateDefinition()
	if not ok then
		error("Invalid merged BloxQL schema definition:\n - " .. table.concat(errs, "\n - "))
	end
	return self._schema
end

function Engine:ComposeSchemas(schemas: { any })
	assert(type(schemas) == "table", "ComposeSchemas expects an array of schema definitions")
	local composed = Schema.new(self._registry)
	for _, def in ipairs(schemas) do
		composed:Merge(def)
	end
	self._schema = composed
	self._executor:ClearCache()
	local ok, errs = self._schema:ValidateDefinition()
	if not ok then
		error("Invalid composed BloxQL schema definition:\n - " .. table.concat(errs, "\n - "))
	end
	return self._schema
end

function Engine:GetType(name: string): any?
	return self._schema:GetType(name)
end

function Engine:GetFields(typeName: string): { [string]: any }?
	return self._schema:GetFields(typeName)
end

function Engine:GetSchema()
	return self._schema
end

function Engine:Introspect(): (any?, ErrorHandler.BloxQLError?)
	if not self._config.EnableIntrospection then
		return nil, ErrorHandler.Create("Schema introspection is disabled in this configuration.", ErrorHandler.Codes.INTROSPECTION_DISABLED)
	end
	return self._schema:Introspect(true), nil
end

function Engine:Validate(query: string | any, variables: { [string]: any }?, options: { OperationName: string? }?): Validator.ValidationResult
	local opName = if type(options) == "table" then options.OperationName else nil
	return Validator.Validate(query, self._schema, variables, self._config, opName)
end

function Engine:Execute(
	query: string | any,
	variables: { [string]: any }?,
	rawContext: { [string]: any }?,
	options: { OperationName: string?, RootValue: any?, IsTrustedContext: boolean? }?
): Executor.ExecutionResponse
	local opName = if type(options) == "table" then options.OperationName else nil
	local rootVal = if type(options) == "table" then options.RootValue else nil
	local isTrusted = if type(options) == "table" and options.IsTrustedContext ~= nil then options.IsTrustedContext else true

	local validation = Validator.Validate(query, self._schema, variables, self._config, opName)
	if not validation.Valid then
		return {
			Data = nil,
			Errors = validation.Errors,
			Extensions = {
				ExecutionTimeMs = 0,
				Metrics = validation.Metrics,
			},
		}
	end

	local ctx = if type(rawContext) == "table" and type((rawContext :: any).HasPermission) == "function"
		then rawContext
		else Context.new(rawContext, { IsTrusted = isTrusted })

	return self._executor:Execute(validation, self._schema, ctx, self._config, if type(query) == "string" then query else nil, rootVal)
end

function Engine:CreateLoader(batchFunction: (keys: { any }) -> { [any]: any }, options: DataLoader.DataLoaderOptions?)
	return DataLoader.new(batchFunction, options)
end

function Engine:FormatQuery(query: string): (string?, { any }?)
	local doc, errs = Parser.Parse(query)
	if #errs > 0 or not doc then
		return nil, errs
	end
	return AST.Print(doc), nil
end

function Engine:ClearCache()
	self._executor:ClearCache()
end

return Engine
