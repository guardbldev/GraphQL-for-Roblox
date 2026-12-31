--!strict
--[[
	BloxQL.Types.ObjectType
	GraphQL Object type definition with fields, arguments, resolvers, and permissions.
]]

export type ArgumentDef = {
	Name: string,
	Type: any,
	Required: boolean,
	DefaultValue: any,
	HasDefault: boolean,
	Description: string?,
}

export type FieldDef = {
	Name: string,
	Type: any,
	Description: string?,
	DeprecationReason: string?,
	Arguments: { [string]: ArgumentDef },
	ArgumentOrder: { string },
	Resolve: ((parent: any, args: { [string]: any }, context: any, info: any) -> any)?,
	Permissions: { string }?,
	Authorize: ((context: any, parent: any, args: { [string]: any }) -> (boolean, string?))?,
	Complexity: any?,
	Cacheable: boolean?,
	CacheTTL: number?,
}

export type ObjectType = {
	Kind: "Object",
	Name: string,
	Description: string?,
	Fields: { [string]: FieldDef },
	FieldOrder: { string },
	GetField: (self: ObjectType, fieldName: string) -> FieldDef?,
	GetFields: (self: ObjectType) -> { [string]: FieldDef },
	AddField: (self: ObjectType, fieldName: string, rawField: any) -> FieldDef,
	AddFields: (self: ObjectType, rawFields: { [string]: any }) -> (),
}

local ObjectTypeModule = {}
ObjectTypeModule.__index = ObjectTypeModule

local function normalizeArguments(rawArgs: { [string]: any }?): ({ [string]: ArgumentDef }, { string })
	local args: { [string]: ArgumentDef } = {}
	local order: { string } = {}
	if type(rawArgs) ~= "table" then
		return args, order
	end
	for argName, argDef in pairs(rawArgs) do
		assert(type(argName) == "string" and argName ~= "", "Argument name must be a non-empty string")
		if type(argDef) == "string" then
			args[argName] = {
				Name = argName,
				Type = argDef,
				Required = string.sub(argDef, -1) == "!",
				DefaultValue = nil,
				HasDefault = false,
				Description = nil,
			}
		else
			assert(type(argDef) == "table" and argDef.Type ~= nil, string.format("Argument '%s' must specify Type", argName))
			local required = argDef.Required == true or (type(argDef.Type) == "string" and string.sub(argDef.Type, -1) == "!")
			args[argName] = {
				Name = argName,
				Type = argDef.Type,
				Required = required,
				DefaultValue = argDef.DefaultValue,
				HasDefault = argDef.DefaultValue ~= nil,
				Description = argDef.Description,
			}
		end
		table.insert(order, argName)
	end
	table.sort(order)
	return args, order
end

local function normalizePermissions(rawPerms: any): { string }?
	if rawPerms == nil then
		return nil
	end
	if type(rawPerms) == "string" then
		return { rawPerms }
	end
	if type(rawPerms) == "table" then
		local list: { string } = {}
		for _, p in ipairs(rawPerms) do
			if type(p) == "string" then
				table.insert(list, p)
			end
		end
		return list
	end
	return nil
end

local function buildField(objectName: string, fieldName: string, rawField: any): FieldDef
	assert(type(fieldName) == "string" and fieldName ~= "", "Field name must be a non-empty string")
	if type(rawField) == "string" then
		return {
			Name = fieldName,
			Type = rawField,
			Description = nil,
			DeprecationReason = nil,
			Arguments = {},
			ArgumentOrder = {},
			Resolve = nil,
			Permissions = nil,
			Authorize = nil,
			Complexity = nil,
			Cacheable = nil,
			CacheTTL = nil,
		}
	end
	assert(type(rawField) == "table" and rawField.Type ~= nil, string.format("Field '%s.%s' must specify Type", objectName, fieldName))
	local args, argOrder = normalizeArguments(rawField.Arguments or rawField.Args)
	return {
		Name = fieldName,
		Type = rawField.Type,
		Description = rawField.Description,
		DeprecationReason = rawField.DeprecationReason,
		Arguments = args,
		ArgumentOrder = argOrder,
		Resolve = rawField.Resolve,
		Permissions = normalizePermissions(rawField.Permissions),
		Authorize = rawField.Authorize,
		Complexity = rawField.Complexity,
		Cacheable = rawField.Cacheable,
		CacheTTL = rawField.CacheTTL,
	}
end

function ObjectTypeModule.new(name: string, definition: any): ObjectType
	assert(type(name) == "string" and name ~= "", "ObjectType name must be a non-empty string")
	assert(type(definition) == "table", "ObjectType definition must be a table")

	local rawFields = definition.Fields or {}
	assert(type(rawFields) == "table", string.format("ObjectType '%s' Fields must be a table", name))

	local self = setmetatable({
		Kind = "Object" :: "Object",
		Name = name,
		Description = definition.Description,
		Fields = {} :: { [string]: FieldDef },
		FieldOrder = {} :: { string },
	}, ObjectTypeModule)

	(self :: any):AddFields(rawFields)

	return (self :: any) :: ObjectType
end

function ObjectTypeModule:AddField(fieldName: string, rawField: any): FieldDef
	local fieldDef = buildField(self.Name, fieldName, rawField)
	if self.Fields[fieldName] == nil then
		table.insert(self.FieldOrder, fieldName)
		table.sort(self.FieldOrder)
	end
	self.Fields[fieldName] = fieldDef
	return fieldDef
end

function ObjectTypeModule:AddFields(rawFields: { [string]: any })
	for fieldName, rawField in pairs(rawFields) do
		self:AddField(fieldName, rawField)
	end
end

function ObjectTypeModule:GetField(fieldName: string): FieldDef?
	local exact = self.Fields[fieldName]
	if exact then
		return exact
	end
	-- Support PascalCase <-> camelCase first-character lookup (e.g. 'name' -> 'Name')
	if #fieldName > 0 then
		local first = string.sub(fieldName, 1, 1)
		local rest = string.sub(fieldName, 2)
		local upperFirst = string.upper(first) .. rest
		if self.Fields[upperFirst] then
			return self.Fields[upperFirst]
		end
		local lowerFirst = string.lower(first) .. rest
		if self.Fields[lowerFirst] then
			return self.Fields[lowerFirst]
		end
	end
	return nil
end

function ObjectTypeModule:GetFields(): { [string]: FieldDef }
	return self.Fields
end

return ObjectTypeModule
