--!strict
--[[
	BloxQL.Types.EnumType
	GraphQL Enum type definition and value validation.
]]

export type EnumValueDef = {
	Name: string,
	Value: any,
	Description: string?,
	DeprecationReason: string?,
}

export type EnumType = {
	Kind: "Enum",
	Name: string,
	Description: string?,
	Values: { [string]: EnumValueDef },
	ValueOrder: { string },
	Serialize: (self: EnumType, value: any) -> (boolean, any, string?),
	ParseValue: (self: EnumType, value: any) -> (boolean, any, string?),
	ParseLiteral: (self: EnumType, astNode: any) -> (boolean, any, string?),
	GetValues: (self: EnumType) -> { EnumValueDef },
}

local EnumTypeModule = {}
EnumTypeModule.__index = EnumTypeModule

function EnumTypeModule.new(name: string, definition: any): EnumType
	assert(type(name) == "string" and name ~= "", "EnumType name must be a non-empty string")
	assert(type(definition) == "table", "EnumType values/definition must be a table")

	local rawValues = definition
	local description: string? = nil
	if type(definition.Values) == "table" then
		rawValues = definition.Values
		description = definition.Description
	end

	local values: { [string]: EnumValueDef } = {}
	local order: { string } = {}

	-- Support array form {"ADMIN", "USER"}
	if #rawValues > 0 then
		for _, item in ipairs(rawValues) do
			assert(type(item) == "string" and item ~= "", "Array enum entries must be non-empty strings")
			values[item] = {
				Name = item,
				Value = item,
				Description = nil,
			}
			table.insert(order, item)
		end
	else
		-- Support dictionary form { ADMIN = { Value = ..., Description = ... } } or { ADMIN = "ADMIN" }
		for k, v in pairs(rawValues) do
			assert(type(k) == "string" and k ~= "", "Enum key must be a non-empty string")
			if type(v) == "table" then
				values[k] = {
					Name = k,
					Value = if v.Value ~= nil then v.Value else k,
					Description = v.Description,
					DeprecationReason = v.DeprecationReason,
				}
			else
				values[k] = {
					Name = k,
					Value = v,
					Description = nil,
				}
			end
			table.insert(order, k)
		end
		table.sort(order)
	end

	assert(#order > 0, string.format("EnumType '%s' must define at least one value", name))

	local self = setmetatable({
		Kind = "Enum" :: "Enum",
		Name = name,
		Description = description,
		Values = values,
		ValueOrder = order,
	}, EnumTypeModule)

	return (self :: any) :: EnumType
end

function EnumTypeModule:Serialize(value: any): (boolean, any, string?)
	if value == nil then
		return true, nil, nil
	end
	for enumName, entry in pairs(self.Values) do
		if entry.Value == value or enumName == value then
			return true, enumName, nil
		end
	end
	return false, nil, string.format("Enum '%s' cannot represent value '%s'.", self.Name, tostring(value))
end

function EnumTypeModule:ParseValue(value: any): (boolean, any, string?)
	if type(value) ~= "string" then
		return false, nil, string.format("Expected Enum '%s' as string, got %s.", self.Name, typeof(value))
	end
	local entry = self.Values[value]
	if not entry then
		return false, nil, string.format("Invalid value %q for Enum '%s'.", value, self.Name)
	end
	return true, entry.Value, nil
end

function EnumTypeModule:ParseLiteral(astNode: any): (boolean, any, string?)
	if astNode.Kind ~= "EnumValue" then
		return false, nil, string.format("Expected Enum '%s' literal, got %s.", self.Name, tostring(astNode.Kind))
	end
	local entry = self.Values[astNode.Value]
	if not entry then
		return false, nil, string.format("Invalid value '%s' for Enum '%s'.", tostring(astNode.Value), self.Name)
	end
	return true, entry.Value, nil
end

function EnumTypeModule:GetValues(): { EnumValueDef }
	local list: { EnumValueDef } = {}
	for _, name in ipairs(self.ValueOrder) do
		table.insert(list, self.Values[name])
	end
	return list
end

return EnumTypeModule
