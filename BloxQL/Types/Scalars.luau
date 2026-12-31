--!strict
--[[
	BloxQL.Types.Scalars
	Built-in GraphQL scalar types (String, Int, Float, Boolean, ID) and custom scalar factory.
]]

export type ScalarType = {
	Kind: "Scalar",
	Name: string,
	Description: string?,
	IsBuiltIn: boolean,
	Serialize: (value: any) -> (boolean, any, string?),
	ParseValue: (value: any) -> (boolean, any, string?),
	ParseLiteral: (astNode: any) -> (boolean, any, string?),
}

local Scalars = {}

local INT_MIN = -2147483648
local INT_MAX = 2147483647

local function isFiniteNumber(v: any): boolean
	return type(v) == "number" and v == v and math.abs(v) ~= math.huge
end

function Scalars.Create(name: string, definition: { [string]: any }?): ScalarType
	assert(type(name) == "string" and name ~= "", "Scalar name must be a non-empty string")
	local def = definition or {}
	local scalar: ScalarType = {
		Kind = "Scalar",
		Name = name,
		Description = def.Description,
		IsBuiltIn = def.IsBuiltIn == true,
		Serialize = def.Serialize or function(value: any): (boolean, any, string?)
			return true, value, nil
		end,
		ParseValue = def.ParseValue or function(value: any): (boolean, any, string?)
			return true, value, nil
		end,
		ParseLiteral = def.ParseLiteral or function(astNode: any): (boolean, any, string?)
			if astNode and astNode.Value ~= nil then
				return true, astNode.Value, nil
			end
			return false, nil, string.format("Invalid literal for scalar '%s'.", name)
		end,
	}
	return scalar
end

function Scalars.IsScalar(t: any): boolean
	return type(t) == "table" and t.Kind == "Scalar"
end

Scalars.BuiltIn = {
	String = Scalars.Create("String", {
		Description = "A UTF-8 character sequence.",
		IsBuiltIn = true,
		Serialize = function(value: any): (boolean, any, string?)
			if value == nil then
				return true, nil, nil
			end
			if type(value) == "string" then
				return true, value, nil
			end
			return false, nil, string.format("String cannot represent non-string value of type %s.", typeof(value))
		end,
		ParseValue = function(value: any): (boolean, any, string?)
			if type(value) ~= "string" then
				return false, nil, string.format("Expected String, got %s.", typeof(value))
			end
			return true, value, nil
		end,
		ParseLiteral = function(astNode: any): (boolean, any, string?)
			if astNode.Kind == "StringValue" then
				return true, astNode.Value, nil
			end
			return false, nil, string.format("Expected String literal, got %s.", tostring(astNode.Kind))
		end,
	}),

	Int = Scalars.Create("Int", {
		Description = "A signed 32-bit integer.",
		IsBuiltIn = true,
		Serialize = function(value: any): (boolean, any, string?)
			if value == nil then
				return true, nil, nil
			end
			if not isFiniteNumber(value) or math.floor(value) ~= value then
				return false, nil, string.format("Int cannot represent non-integer value: %s.", tostring(value))
			end
			if value < INT_MIN or value > INT_MAX then
				return false, nil, string.format("Int value %d exceeds 32-bit signed integer range.", value)
			end
			return true, value, nil
		end,
		ParseValue = function(value: any): (boolean, any, string?)
			if not isFiniteNumber(value) or math.floor(value) ~= value then
				return false, nil, string.format("Expected Int, got %s.", tostring(value))
			end
			if value < INT_MIN or value > INT_MAX then
				return false, nil, string.format("Int value %d exceeds 32-bit signed integer range.", value)
			end
			return true, value, nil
		end,
		ParseLiteral = function(astNode: any): (boolean, any, string?)
			if astNode.Kind == "IntValue" then
				local n = tonumber(astNode.Value)
				if n and math.floor(n) == n and n >= INT_MIN and n <= INT_MAX then
					return true, n, nil
				end
				return false, nil, string.format("Int literal %s exceeds 32-bit signed integer range.", tostring(astNode.Value))
			end
			return false, nil, string.format("Expected Int literal, got %s.", tostring(astNode.Kind))
		end,
	}),

	Float = Scalars.Create("Float", {
		Description = "A signed double-precision floating-point value.",
		IsBuiltIn = true,
		Serialize = function(value: any): (boolean, any, string?)
			if value == nil then
				return true, nil, nil
			end
			if not isFiniteNumber(value) then
				return false, nil, string.format("Float cannot represent non-finite value: %s.", tostring(value))
			end
			return true, value, nil
		end,
		ParseValue = function(value: any): (boolean, any, string?)
			if not isFiniteNumber(value) then
				return false, nil, string.format("Expected Float, got %s.", tostring(value))
			end
			return true, value, nil
		end,
		ParseLiteral = function(astNode: any): (boolean, any, string?)
			if astNode.Kind == "FloatValue" or astNode.Kind == "IntValue" then
				local n = tonumber(astNode.Value)
				if isFiniteNumber(n) then
					return true, n, nil
				end
			end
			return false, nil, string.format("Expected Float literal, got %s.", tostring(astNode.Kind))
		end,
	}),

	Boolean = Scalars.Create("Boolean", {
		Description = "Represents true or false.",
		IsBuiltIn = true,
		Serialize = function(value: any): (boolean, any, string?)
			if value == nil then
				return true, nil, nil
			end
			if type(value) ~= "boolean" then
				return false, nil, string.format("Boolean cannot represent non-boolean value of type %s.", typeof(value))
			end
			return true, value, nil
		end,
		ParseValue = function(value: any): (boolean, any, string?)
			if type(value) ~= "boolean" then
				return false, nil, string.format("Expected Boolean, got %s.", typeof(value))
			end
			return true, value, nil
		end,
		ParseLiteral = function(astNode: any): (boolean, any, string?)
			if astNode.Kind == "BooleanValue" then
				return true, astNode.Value == true, nil
			end
			return false, nil, string.format("Expected Boolean literal, got %s.", tostring(astNode.Kind))
		end,
	}),

	ID = Scalars.Create("ID", {
		Description = "A unique identifier, serialized as a String and accepting String or Int input.",
		IsBuiltIn = true,
		Serialize = function(value: any): (boolean, any, string?)
			if value == nil then
				return true, nil, nil
			end
			if type(value) == "string" then
				return true, value, nil
			elseif isFiniteNumber(value) and math.floor(value) == value then
				return true, tostring(value), nil
			end
			return false, nil, string.format("ID cannot represent value of type %s.", typeof(value))
		end,
		ParseValue = function(value: any): (boolean, any, string?)
			if type(value) == "string" then
				return true, value, nil
			elseif isFiniteNumber(value) and math.floor(value) == value then
				return true, tostring(value), nil
			end
			return false, nil, string.format("Expected ID (String or Int), got %s.", typeof(value))
		end,
		ParseLiteral = function(astNode: any): (boolean, any, string?)
			if astNode.Kind == "StringValue" then
				return true, astNode.Value, nil
			elseif astNode.Kind == "IntValue" then
				return true, astNode.Value, nil
			end
			return false, nil, string.format("Expected ID (String or Int) literal, got %s.", tostring(astNode.Kind))
		end,
	}),
}

return Scalars
