--!strict
--[[
	BloxQL.Core.TypeRegistry
	Central registry for built-in scalars and developer-defined types.
]]

local BloxQLRoot = script.Parent.Parent
local TypesFolder = BloxQLRoot:WaitForChild("Types")

local Scalars = require(TypesFolder:WaitForChild("Scalars"))
local ListType = require(TypesFolder:WaitForChild("ListType"))

export type TypeRegistry = {
	Types: { [string]: any },
	TypeOrder: { string },
	Register: (self: TypeRegistry, typeDef: any) -> any,
	Get: (self: TypeRegistry, name: string) -> any?,
	Has: (self: TypeRegistry, name: string) -> boolean,
	GetAll: (self: TypeRegistry, includeBuiltIn: boolean?) -> { [string]: any },
	GetTypeNames: (self: TypeRegistry, includeBuiltIn: boolean?) -> { string },
	IsInputType: (self: TypeRegistry, typeName: string) -> boolean,
	IsOutputType: (self: TypeRegistry, typeName: string) -> boolean,
	ResolveTypeRef: (self: TypeRegistry, refInput: any) -> (boolean, ListType.TypeRef?, any?, string?),
}

local TypeRegistryModule = {}
TypeRegistryModule.__index = TypeRegistryModule

function TypeRegistryModule.new(): TypeRegistry
	local self = setmetatable({
		Types = {} :: { [string]: any },
		TypeOrder = {} :: { string },
	}, TypeRegistryModule)

	-- Register built-in scalars
	for _, scalarName in ipairs({ "String", "Int", "Float", "Boolean", "ID" }) do
		local scalar = (Scalars.BuiltIn :: { [string]: any })[scalarName]
		(self :: any):Register(scalar)
	end

	return (self :: any) :: TypeRegistry
end

function TypeRegistryModule:Register(typeDef: any): any
	assert(type(typeDef) == "table" and type(typeDef.Name) == "string" and typeDef.Name ~= "", "Type definition must have a valid Name")
	assert(typeDef.Kind == "Scalar" or typeDef.Kind == "Object" or typeDef.Kind == "Enum" or typeDef.Kind == "InputObject", "Unsupported type Kind: " .. tostring(typeDef.Kind))

	if self.Types[typeDef.Name] == nil then
		table.insert(self.TypeOrder, typeDef.Name)
	end
	self.Types[typeDef.Name] = typeDef
	return typeDef
end

function TypeRegistryModule:Get(name: string): any?
	return self.Types[name]
end

function TypeRegistryModule:Has(name: string): boolean
	return self.Types[name] ~= nil
end

function TypeRegistryModule:GetAll(includeBuiltIn: boolean?): { [string]: any }
	local include = if includeBuiltIn == nil then true else includeBuiltIn
	local out: { [string]: any } = {}
	for name, t in pairs(self.Types) do
		if include or not t.IsBuiltIn then
			out[name] = t
		end
	end
	return out
end

function TypeRegistryModule:GetTypeNames(includeBuiltIn: boolean?): { string }
	local include = if includeBuiltIn == nil then true else includeBuiltIn
	local names: { string } = {}
	for _, name in ipairs(self.TypeOrder) do
		local t = self.Types[name]
		if t and (include or not t.IsBuiltIn) then
			table.insert(names, name)
		end
	end
	return names
end

function TypeRegistryModule:IsInputType(typeName: string): boolean
	local t = self.Types[typeName]
	if not t then
		return false
	end
	return t.Kind == "Scalar" or t.Kind == "Enum" or t.Kind == "InputObject"
end

function TypeRegistryModule:IsOutputType(typeName: string): boolean
	local t = self.Types[typeName]
	if not t then
		return false
	end
	return t.Kind == "Scalar" or t.Kind == "Enum" or t.Kind == "Object"
end

function TypeRegistryModule:ResolveTypeRef(refInput: any): (boolean, ListType.TypeRef?, any?, string?)
	local ok, typeRef, parseErr = ListType.TryParse(refInput)
	if not ok or not typeRef then
		return false, nil, nil, parseErr or "Invalid type reference"
	end
	local baseName = ListType.GetNamedTypeName(typeRef)
	local baseType = self.Types[baseName]
	if not baseType then
		return false, typeRef, nil, string.format("Unknown type '%s'.", baseName)
	end
	return true, typeRef, baseType, nil
end

return TypeRegistryModule
