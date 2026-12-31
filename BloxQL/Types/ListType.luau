--!strict
--[[
	BloxQL.Types.ListType
	List & NonNull type wrappers, type string parser, and compatibility checker.
]]

export type TypeRef =
	{
		Kind: "Named",
		Name: string,
	}
	| {
		Kind: "List",
		OfType: TypeRef,
	}
	| {
		Kind: "NonNull",
		OfType: TypeRef,
	}

local ListType = {}

function ListType.Named(name: string): TypeRef
	return {
		Kind = "Named",
		Name = name,
	}
end

function ListType.List(ofType: any): TypeRef
	return {
		Kind = "List",
		OfType = ListType.Parse(ofType),
	}
end

function ListType.NonNull(ofType: any): TypeRef
	local inner = ListType.Parse(ofType)
	if inner.Kind == "NonNull" then
		return inner
	end
	return {
		Kind = "NonNull",
		OfType = inner,
	}
end

local function parseTypeString(str: string): TypeRef
	local trimmed = string.match(str, "^%s*(.-)%s*$") or str
	assert(trimmed ~= "", "Type reference string cannot be empty")

	if string.sub(trimmed, -1) == "!" then
		local inner = string.sub(trimmed, 1, -2)
		return ListType.NonNull(parseTypeString(inner))
	end

	if string.sub(trimmed, 1, 1) == "[" and string.sub(trimmed, -1) == "]" then
		local inner = string.sub(trimmed, 2, -2)
		return ListType.List(parseTypeString(inner))
	end

	assert(string.match(trimmed, "^[_A-Za-z][_0-9A-Za-z]*$") ~= nil, string.format("Invalid type reference %q", str))
	return ListType.Named(trimmed)
end

function ListType.Parse(input: any): TypeRef
	if type(input) == "string" then
		return parseTypeString(input)
	end
	if type(input) == "table" then
		local kind = input.Kind
		if kind == "Named" and type(input.Name) == "string" then
			return input :: TypeRef
		elseif kind == "List" and input.OfType then
			return {
				Kind = "List",
				OfType = ListType.Parse(input.OfType),
			}
		elseif kind == "NonNull" and input.OfType then
			return {
				Kind = "NonNull",
				OfType = ListType.Parse(input.OfType),
			}
		-- AST Nodes
		elseif kind == "NamedType" and input.Name then
			return ListType.Named(input.Name.Value)
		elseif kind == "ListType" and input.Type then
			return ListType.List(ListType.Parse(input.Type))
		elseif kind == "NonNullType" and input.Type then
			return ListType.NonNull(ListType.Parse(input.Type))
		-- Direct Type Definition object (Scalar, Object, Enum, InputObject)
		elseif type(input.Name) == "string" and (kind == "Scalar" or kind == "Object" or kind == "Enum" or kind == "InputObject") then
			return ListType.Named(input.Name)
		end
	end
	error("Invalid type reference passed to ListType.Parse: " .. tostring(input))
end

function ListType.TryParse(input: any): (boolean, TypeRef?, string?)
	local ok, res = pcall(ListType.Parse, input)
	if ok then
		return true, res, nil
	end
	return false, nil, tostring(res)
end

function ListType.Format(typeRef: TypeRef): string
	if typeRef.Kind == "Named" then
		return typeRef.Name
	elseif typeRef.Kind == "List" then
		return "[" .. ListType.Format(typeRef.OfType) .. "]"
	elseif typeRef.Kind == "NonNull" then
		return ListType.Format(typeRef.OfType) .. "!"
	end
	return ""
end

function ListType.GetNamedTypeName(typeRef: TypeRef): string
	local cur: any = typeRef
	while cur and cur.Kind ~= "Named" do
		cur = cur.OfType
	end
	return if cur then cur.Name else ""
end

function ListType.IsNonNull(typeRef: TypeRef): boolean
	return typeRef.Kind == "NonNull"
end

function ListType.IsList(typeRef: TypeRef): boolean
	local cur: TypeRef = typeRef
	if cur.Kind == "NonNull" then
		cur = cur.OfType
	end
	return cur.Kind == "List"
end

function ListType.UnwrapNonNull(typeRef: TypeRef): TypeRef
	if typeRef.Kind == "NonNull" then
		return typeRef.OfType
	end
	return typeRef
end

-- Checks whether variableType can be assigned to locationType (GraphQL spec IsVariableUsageAllowed)
function ListType.IsTypeCompatible(variableType: TypeRef, locationType: TypeRef): boolean
	if locationType.Kind == "NonNull" then
		if variableType.Kind ~= "NonNull" then
			return false
		end
		return ListType.IsTypeCompatible(variableType.OfType, locationType.OfType)
	end
	if variableType.Kind == "NonNull" then
		return ListType.IsTypeCompatible(variableType.OfType, locationType)
	end
	if locationType.Kind == "List" then
		if variableType.Kind ~= "List" then
			return false
		end
		return ListType.IsTypeCompatible(variableType.OfType, locationType.OfType)
	end
	if variableType.Kind == "List" then
		return false
	end
	return variableType.Name == locationType.Name
end

return ListType
