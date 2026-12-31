--!strict
--[[
	BloxQL.Core.Schema
	Manages Query/Mutation root types, schema composition, validation, and introspection.
]]

local BloxQLRoot = script.Parent.Parent
local TypesFolder = BloxQLRoot:WaitForChild("Types")

local ObjectType = require(TypesFolder:WaitForChild("ObjectType"))
local ListType = require(TypesFolder:WaitForChild("ListType"))

export type Schema = {
	Registry: any,
	Query: ObjectType.ObjectType?,
	Mutation: ObjectType.ObjectType?,
	Description: string?,
	Merge: (self: Schema, definition: any) -> Schema,
	GetQueryType: (self: Schema) -> ObjectType.ObjectType?,
	GetMutationType: (self: Schema) -> ObjectType.ObjectType?,
	GetType: (self: Schema, name: string) -> any?,
	GetFields: (self: Schema, typeName: string) -> { [string]: ObjectType.FieldDef }?,
	ValidateDefinition: (self: Schema) -> (boolean, { string }),
	Introspect: (self: Schema, includeBuiltIn: boolean?) -> { [string]: any },
}

local SchemaModule = {}
SchemaModule.__index = SchemaModule

local function isObjectTypeInstance(v: any): boolean
	return type(v) == "table" and v.Kind == "Object" and type(v.GetField) == "function"
end

local function registerTypeList(registry: any, typesList: any)
	if type(typesList) ~= "table" then
		return
	end
	if #typesList > 0 then
		for _, t in ipairs(typesList) do
			registry:Register(t)
		end
	else
		for _, t in pairs(typesList) do
			registry:Register(t)
		end
	end
end

function SchemaModule.new(registry: any, definition: any?): Schema
	local self = setmetatable({
		Registry = registry,
		Query = nil :: ObjectType.ObjectType?,
		Mutation = nil :: ObjectType.ObjectType?,
		Description = nil :: string?,
	}, SchemaModule)

	if definition then
		(self :: any):Merge(definition)
	end

	return (self :: any) :: Schema
end

function SchemaModule:Merge(definition: any): Schema
	assert(type(definition) == "table", "Schema definition must be a table")

	if definition.Description ~= nil then
		self.Description = definition.Description
	end

	if definition.Types then
		registerTypeList(self.Registry, definition.Types)
	end

	-- Support merging another Schema instance
	if definition.Registry and (definition.Query or definition.Mutation) and definition.GetQueryType then
		for _, t in pairs(definition.Registry:GetAll(false)) do
			self.Registry:Register(t)
		end
		if definition.Query then
			self:Merge({ Query = definition.Query })
		end
		if definition.Mutation then
			self:Merge({ Mutation = definition.Mutation })
		end
		return (self :: any) :: Schema
	end

	if definition.Query then
		local qFields = if isObjectTypeInstance(definition.Query) then definition.Query.Fields else definition.Query
		if self.Query then
			self.Query:AddFields(qFields)
		else
			if isObjectTypeInstance(definition.Query) then
				self.Query = definition.Query
			else
				self.Query = ObjectType.new("Query", { Description = "Root query type", Fields = qFields })
			end
		end
		self.Registry:Register(self.Query)
	end

	if definition.Mutation then
		local mFields = if isObjectTypeInstance(definition.Mutation) then definition.Mutation.Fields else definition.Mutation
		if self.Mutation then
			self.Mutation:AddFields(mFields)
		else
			if isObjectTypeInstance(definition.Mutation) then
				self.Mutation = definition.Mutation
			else
				self.Mutation = ObjectType.new("Mutation", { Description = "Root mutation type", Fields = mFields })
			end
		end
		self.Registry:Register(self.Mutation)
	end

	return (self :: any) :: Schema
end

function SchemaModule:GetQueryType(): ObjectType.ObjectType?
	return self.Query
end

function SchemaModule:GetMutationType(): ObjectType.ObjectType?
	return self.Mutation
end

function SchemaModule:GetType(name: string): any?
	return self.Registry:Get(name)
end

function SchemaModule:GetFields(typeName: string): { [string]: any }?
	local t = self.Registry:Get(typeName)
	if t and type(t.GetFields) == "function" then
		return t:GetFields()
	end
	return nil
end

function SchemaModule:ValidateDefinition(): (boolean, { string })
	local errs: { string } = {}
	for typeName, t in pairs(self.Registry:GetAll(true)) do
		if t.Kind == "Object" then
			for fieldName, fieldDef in pairs(t.Fields) do
				local ok, typeRef, _, err = self.Registry:ResolveTypeRef(fieldDef.Type)
				if not ok or not typeRef then
					table.insert(errs, string.format("Field '%s.%s': %s", typeName, fieldName, err or "invalid type"))
				else
					local baseName = ListType.GetNamedTypeName(typeRef)
					if not self.Registry:IsOutputType(baseName) then
						table.insert(errs, string.format("Field '%s.%s' cannot have input type '%s' as output type.", typeName, fieldName, baseName))
					end
				end
				for argName, argDef in pairs(fieldDef.Arguments) do
					local aOk, aRef, _, aErr = self.Registry:ResolveTypeRef(argDef.Type)
					if not aOk or not aRef then
						table.insert(errs, string.format("Argument '%s.%s(%s)': %s", typeName, fieldName, argName, aErr or "invalid type"))
					else
						local baseName = ListType.GetNamedTypeName(aRef)
						if not self.Registry:IsInputType(baseName) then
							table.insert(errs, string.format("Argument '%s.%s(%s)' cannot use output type '%s'.", typeName, fieldName, argName, baseName))
						end
					end
				end
			end
		elseif t.Kind == "InputObject" then
			for fieldName, fieldDef in pairs(t.Fields) do
				local ok, typeRef, _, err = self.Registry:ResolveTypeRef(fieldDef.Type)
				if not ok or not typeRef then
					table.insert(errs, string.format("Input field '%s.%s': %s", typeName, fieldName, err or "invalid type"))
				else
					local baseName = ListType.GetNamedTypeName(typeRef)
					if not self.Registry:IsInputType(baseName) then
						table.insert(errs, string.format("Input field '%s.%s' cannot use non-input type '%s'.", typeName, fieldName, baseName))
					end
				end
			end
		end
	end
	return #errs == 0, errs
end

local function describeType(t: any): { [string]: any }
	local info: { [string]: any } = {
		name = t.Name,
		kind = string.upper(t.Kind),
		description = t.Description,
		isBuiltIn = t.IsBuiltIn == true,
	}
	if t.Kind == "Object" then
		local fields = {}
		for _, fName in ipairs(t.FieldOrder) do
			local f = t.Fields[fName]
			local args = {}
			for _, aName in ipairs(f.ArgumentOrder) do
				local a = f.Arguments[aName]
				local ok, ref = pcall(ListType.Parse, a.Type)
				table.insert(args, {
					name = a.Name,
					type = if ok and ref then ListType.Format(ref) else tostring(a.Type),
					required = a.Required,
					defaultValue = a.DefaultValue,
					description = a.Description,
				})
			end
			local fOk, fRef = pcall(ListType.Parse, f.Type)
			table.insert(fields, {
				name = f.Name,
				type = if fOk and fRef then ListType.Format(fRef) else tostring(f.Type),
				description = f.Description,
				deprecationReason = f.DeprecationReason,
				arguments = args,
				permissions = f.Permissions,
			})
		end
		info.fields = fields
	elseif t.Kind == "InputObject" then
		local inputFields = {}
		for _, fName in ipairs(t.FieldOrder) do
			local f = t.Fields[fName]
			local fOk, fRef = pcall(ListType.Parse, f.Type)
			table.insert(inputFields, {
				name = f.Name,
				type = if fOk and fRef then ListType.Format(fRef) else tostring(f.Type),
				required = f.Required,
				defaultValue = f.DefaultValue,
				description = f.Description,
			})
		end
		info.inputFields = inputFields
	elseif t.Kind == "Enum" then
		local enumValues = {}
		for _, vName in ipairs(t.ValueOrder) do
			local v = t.Values[vName]
			table.insert(enumValues, {
				name = v.Name,
				description = v.Description,
				deprecationReason = v.DeprecationReason,
			})
		end
		info.enumValues = enumValues
	end
	return info
end

function SchemaModule:Introspect(includeBuiltIn: boolean?): { [string]: any }
	local inc = if includeBuiltIn == nil then true else includeBuiltIn
	local typesOut = {}
	for _, name in ipairs(self.Registry:GetTypeNames(inc)) do
		local t = self.Registry:Get(name)
		if t then
			table.insert(typesOut, describeType(t))
		end
	end
	return {
		description = self.Description,
		queryType = if self.Query then { name = self.Query.Name } else nil,
		mutationType = if self.Mutation then { name = self.Mutation.Name } else nil,
		types = typesOut,
	}
end

return SchemaModule
