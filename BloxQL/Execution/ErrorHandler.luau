--!strict
--[[
	BloxQL.Execution.ErrorHandler
	Standardized error construction, internal error sanitization, and GraphQL JSON normalization.
]]

export type ErrorLocation = {
	Line: number,
	Column: number,
}

export type BloxQLError = {
	Message: string,
	Code: string,
	Path: { string | number }?,
	Locations: { ErrorLocation }?,
	Extensions: { [string]: any }?,
}

local ErrorHandler = {}

ErrorHandler.Codes = {
	SYNTAX_ERROR = "SYNTAX_ERROR",
	PARSE_ERROR = "PARSE_ERROR",
	VALIDATION_ERROR = "VALIDATION_ERROR",
	UNKNOWN_FIELD = "UNKNOWN_FIELD",
	UNKNOWN_TYPE = "UNKNOWN_TYPE",
	UNKNOWN_ARGUMENT = "UNKNOWN_ARGUMENT",
	MISSING_REQUIRED_ARGUMENT = "MISSING_REQUIRED_ARGUMENT",
	INVALID_ARGUMENT_TYPE = "INVALID_ARGUMENT_TYPE",
	INVALID_SCALAR_VALUE = "INVALID_SCALAR_VALUE",
	INVALID_ENUM_VALUE = "INVALID_ENUM_VALUE",
	INVALID_INPUT_OBJECT = "INVALID_INPUT_OBJECT",
	INVALID_NESTED_SELECTION = "INVALID_NESTED_SELECTION",
	MISSING_SELECTION_SET = "MISSING_SELECTION_SET",
	INVALID_ALIAS = "INVALID_ALIAS",
	INVALID_VARIABLE_TYPE = "INVALID_VARIABLE_TYPE",
	UNKNOWN_VARIABLE = "UNKNOWN_VARIABLE",
	MISSING_REQUIRED_VARIABLE = "MISSING_REQUIRED_VARIABLE",
	INVALID_QUERY_STRUCTURE = "INVALID_QUERY_STRUCTURE",
	UNKNOWN_FRAGMENT = "UNKNOWN_FRAGMENT",
	FRAGMENT_CYCLE = "FRAGMENT_CYCLE",
	MAX_DEPTH_EXCEEDED = "MAX_DEPTH_EXCEEDED",
	MAX_COMPLEXITY_EXCEEDED = "MAX_COMPLEXITY_EXCEEDED",
	MAX_FIELDS_EXCEEDED = "MAX_FIELDS_EXCEEDED",
	MAX_ALIASES_EXCEEDED = "MAX_ALIASES_EXCEEDED",
	QUERY_TOO_LARGE = "QUERY_TOO_LARGE",
	EXECUTION_TIMEOUT = "EXECUTION_TIMEOUT",
	RESOLVER_ERROR = "RESOLVER_ERROR",
	INTERNAL_ERROR = "INTERNAL_ERROR",
	PERMISSION_DENIED = "PERMISSION_DENIED",
	NON_NULL_VIOLATION = "NON_NULL_VIOLATION",
	INTROSPECTION_DISABLED = "INTROSPECTION_DISABLED",
	MISSING_SCHEMA = "MISSING_SCHEMA",
	MUTATION_NOT_DEFINED = "MUTATION_NOT_DEFINED",
}

local function clonePath(path: { string | number }?): { string | number }?
	if not path then
		return nil
	end
	local copy: { string | number } = {}
	for i, v in ipairs(path) do
		copy[i] = v
	end
	return copy
end

local function extractLocation(astNode: any?): { ErrorLocation }?
	if type(astNode) == "table" and type(astNode.Location) == "table" then
		return {
			{
				Line = astNode.Location.Line,
				Column = astNode.Location.Column,
			},
		}
	end
	return nil
end

function ErrorHandler.Create(
	message: string,
	code: string,
	path: { string | number }?,
	locationsOrNode: any?,
	extensions: { [string]: any }?
): BloxQLError
	local locs: { ErrorLocation }? = nil
	if type(locationsOrNode) == "table" then
		if locationsOrNode.Kind ~= nil then
			locs = extractLocation(locationsOrNode)
		elseif #locationsOrNode > 0 and type(locationsOrNode[1]) == "table" and locationsOrNode[1].Line ~= nil then
			locs = locationsOrNode
		elseif locationsOrNode.Line ~= nil then
			locs = { { Line = locationsOrNode.Line, Column = locationsOrNode.Column } }
		end
	end

	return {
		Message = message,
		Code = code,
		Path = clonePath(path),
		Locations = locs,
		Extensions = extensions,
	}
end

-- Explicitly tagged safe error messages from resolvers: ErrorHandler.PublicError("message", "CODE")
local PUBLIC_PREFIX = "[BloxQL:Public]"

function ErrorHandler.PublicError(message: string, code: string?): string
	return PUBLIC_PREFIX .. (code or ErrorHandler.Codes.RESOLVER_ERROR) .. ":" .. message
end

function ErrorHandler.FromResolverException(
	rawErr: any,
	path: { string | number }?,
	astNode: any?,
	exposeInternal: boolean
): BloxQLError
	local errStr = tostring(rawErr)
	-- Check explicit public error marker
	if string.sub(errStr, 1, #PUBLIC_PREFIX) == PUBLIC_PREFIX then
		local rest = string.sub(errStr, #PUBLIC_PREFIX + 1)
		local sep = string.find(rest, ":", 1, true)
		if sep then
			local code = string.sub(rest, 1, sep - 1)
			local msg = string.sub(rest, sep + 1)
			return ErrorHandler.Create(msg, if code ~= "" then code else ErrorHandler.Codes.RESOLVER_ERROR, path, astNode)
		end
	end

	if exposeInternal then
		return ErrorHandler.Create(errStr, ErrorHandler.Codes.RESOLVER_ERROR, path, astNode)
	end

	-- Strip Roblox script/line/stack prefixes to never leak server internals
	return ErrorHandler.Create("An internal error occurred while resolving this field.", ErrorHandler.Codes.INTERNAL_ERROR, path, astNode)
end

function ErrorHandler.ToGraphQLJSONError(err: BloxQLError): { [string]: any }
	local out: { [string]: any } = {
		message = err.Message,
		extensions = {
			code = err.Code,
		},
	}
	if err.Locations then
		local locs = {}
		for _, l in ipairs(err.Locations) do
			table.insert(locs, { line = l.Line, column = l.Column })
		end
		out.locations = locs
	end
	if err.Path then
		out.path = err.Path
	end
	if err.Extensions then
		for k, v in pairs(err.Extensions) do
			out.extensions[k] = v
		end
	end
	return out
end

return ErrorHandler
