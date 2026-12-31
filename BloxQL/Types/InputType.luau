--!strict
--[[
	BloxQL.Types.InputType
	GraphQL Input Object type definition.
]]

export type InputFieldDef = {
	Name: string,
	Type: any,
	Required: boolean,
	DefaultValue: any,
	HasDefault: boolean,
	Description: string?,
}

export type InputType = {
	Kind: "InputObject",
	Name: string,
	Description: string?,
	Fields: { [string]: InputFieldDef },
	FieldOrder: { string },
	GetField: (self: InputType, fieldName: string) -> InputFieldDef?,
	GetFields: (self: InputType) -> { [string]: InputFieldDef },
}

local InputTypeModule = {}
InputTypeModule.__index = InputTypeModule

function InputTypeModule.new(name: string, definition: any): InputType
	assert(type(name) == "string" and name ~= "", "InputType name must be a non-empty string")
	assert(type(definition) == "table", "InputType definition must be a table")

	local rawFields = definition.Fields or definition
	assert(type(rawFields) == "table", string.format("InputType '%s' must define Fields", name))

	local fields: { [string]: InputFieldDef } = {}
	local order: { string } = {}

	for fieldName, fieldDef in pairs(rawFields) do
		if fieldName ~= "Description" and fieldName ~= "Fields" then
			assert(type(fieldName) == "string" and fieldName ~= "", "Input field name must be a non-empty string")
			if type(fieldDef) == "string" then
				fields[fieldName] = {
					Name = fieldName,
					Type = fieldDef,
					Required = string.sub(fieldDef, -1) == "!",
					DefaultValue = nil,
					HasDefault = false,
					Description = nil,
				}
			else
				assert(type(fieldDef) == "table" and fieldDef.Type ~= nil, string.format("Input field '%s.%s' must specify Type", name, fieldName))
				local isNonNull = fieldDef.Required == true or (type(fieldDef.Type) == "string" and string.sub(fieldDef.Type, -1) == "!")
				fields[fieldName] = {
					Name = fieldName,
					Type = fieldDef.Type,
					Required = isNonNull,
					DefaultValue = fieldDef.DefaultValue,
					HasDefault = fieldDef.DefaultValue ~= nil,
					Description = fieldDef.Description,
				}
			end
			table.insert(order, fieldName)
		end
	end

	table.sort(order)

	local self = setmetatable({
		Kind = "InputObject" :: "InputObject",
		Name = name,
		Description = definition.Description,
		Fields = fields,
		FieldOrder = order,
	}, InputTypeModule)

	return (self :: any) :: InputType
end

function InputTypeModule:GetField(fieldName: string): InputFieldDef?
	return self.Fields[fieldName]
end

function InputTypeModule:GetFields(): { [string]: InputFieldDef }
	return self.Fields
end

return InputTypeModule
