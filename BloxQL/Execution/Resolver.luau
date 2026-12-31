--!strict
--[[
	BloxQL.Execution.Resolver
	Field argument coercion, permission enforcement, default resolution, and error isolation.
]]

local BloxQLRoot = script.Parent.Parent
local ArgumentValidator = require(BloxQLRoot:WaitForChild("Validation"):WaitForChild("ArgumentValidator"))
local ListType = require(BloxQLRoot:WaitForChild("Types"):WaitForChild("ListType"))
local ErrorHandler = require(script.Parent:WaitForChild("ErrorHandler"))

export type ResolveInfo = {
	FieldName: string,
	ResponseKey: string,
	ParentType: any,
	ReturnType: ListType.TypeRef?,
	Path: { string | number },
	Schema: any,
	Operation: string,
	FieldNode: any,
}

local Resolver = {}
local Codes = ErrorHandler.Codes

function Resolver.CoerceFieldArguments(
	fieldDef: any,
	fieldNode: any,
	schema: any,
	varDefs: { [string]: any },
	preparedVars: { [string]: any }
): (boolean, { [string]: any }, string?, string?)
	local args: { [string]: any } = {}
	local definedArgs = fieldDef.Arguments or {}
	local seen: { [string]: boolean } = {}

	for _, argNode in ipairs(fieldNode.Arguments or {}) do
		local argName = argNode.Name.Value
		seen[argName] = true
		local argDef = definedArgs[argName]
		if argDef then
			local okRef, argRef = schema.Registry:ResolveTypeRef(argDef.Type)
			if okRef and argRef then
				local effectiveRef = if argDef.Required and argRef.Kind ~= "NonNull" then ListType.NonNull(argRef) else argRef
				local okVal, val, errMsg, errCode = ArgumentValidator.CoerceASTValue(
					effectiveRef,
					argNode.Value,
					schema,
					varDefs,
					preparedVars,
					argName
				)
				if not okVal then
					return false, args, errMsg, errCode
				end
				args[argName] = val
			end
		end
	end

	for _, argName in ipairs(fieldDef.ArgumentOrder or {}) do
		if not seen[argName] then
			local argDef = definedArgs[argName]
			if argDef.HasDefault then
				args[argName] = argDef.DefaultValue
			end
		end
	end

	return true, args, nil, nil
end

function Resolver.ShouldIncludeSelection(
	directives: { any }?,
	schema: any,
	varDefs: { [string]: any },
	preparedVars: { [string]: any }
): boolean
	if not directives or #directives == 0 then
		return true
	end
	local boolRef = ListType.NonNull("Boolean")
	for _, dir in ipairs(directives) do
		local name = dir.Name.Value
		local ifVal: boolean? = nil
		for _, arg in ipairs(dir.Arguments or {}) do
			if arg.Name.Value == "if" then
				local ok, coerced = ArgumentValidator.CoerceASTValue(boolRef, arg.Value, schema, varDefs, preparedVars, "@" .. name .. "(if)")
				if ok then
					ifVal = coerced == true
				end
			end
		end
		if name == "skip" and ifVal == true then
			return false
		elseif name == "include" and ifVal == false then
			return false
		end
	end
	return true
end

function Resolver.CheckPermissions(
	fieldDef: any,
	parent: any,
	args: { [string]: any },
	context: any
): (boolean, string?)
	if fieldDef.Permissions and #fieldDef.Permissions > 0 then
		if not context or type(context.HasAllPermissions) ~= "function" then
			return false, string.format("Field '%s' requires authentication/permissions.", fieldDef.Name)
		end
		if not context:HasAllPermissions(fieldDef.Permissions) then
			return false, string.format("Insufficient permissions to access field '%s'.", fieldDef.Name)
		end
	end

	if type(fieldDef.Authorize) == "function" then
		local okCall, allowed, reason = pcall(fieldDef.Authorize, context, parent, args)
		if not okCall then
			return false, "Authorization check failed."
		end
		if not allowed then
			return false, reason or string.format("Not authorized to access field '%s'.", fieldDef.Name)
		end
	end

	return true, nil
end

function Resolver.DefaultResolve(parent: any, fieldName: string, astFieldName: string?): any
	if parent == nil then
		return nil
	end

	if type(parent) == "table" then
		local v = parent[fieldName]
		if v ~= nil then
			if type(v) == "function" then
				return v(parent)
			end
			return v
		end
		if astFieldName and astFieldName ~= fieldName then
			v = parent[astFieldName]
			if v ~= nil then
				if type(v) == "function" then
					return v(parent)
				end
				return v
			end
		end
		-- Try lower/upper first letter fallback on plain Lua tables
		if #fieldName > 0 then
			local first = string.sub(fieldName, 1, 1)
			local rest = string.sub(fieldName, 2)
			local lowerKey = string.lower(first) .. rest
			local upperKey = string.upper(first) .. rest
			if parent[lowerKey] ~= nil then
				return parent[lowerKey]
			elseif parent[upperKey] ~= nil then
				return parent[upperKey]
			end
		end
		return nil
	end

	if typeof(parent) == "Instance" then
		local okProp, propVal = pcall(function()
			return (parent :: any)[fieldName]
		end)
		if okProp and typeof(propVal) ~= "RBXScriptSignal" and type(propVal) ~= "function" then
			return propVal
		end
		if astFieldName and astFieldName ~= fieldName then
			local okAlt, altVal = pcall(function()
				return (parent :: any)[astFieldName]
			end)
			if okAlt and typeof(altVal) ~= "RBXScriptSignal" and type(altVal) ~= "function" then
				return altVal
			end
		end
		local attr = parent:GetAttribute(fieldName)
		if attr ~= nil then
			return attr
		end
		if astFieldName then
			return parent:GetAttribute(astFieldName)
		end
	end

	return nil
end

function Resolver.ResolveField(
	fieldDef: any,
	parent: any,
	args: { [string]: any },
	context: any,
	info: ResolveInfo,
	exposeInternalErrors: boolean
): (boolean, any, ErrorHandler.BloxQLError?)
	local allowed, permErr = Resolver.CheckPermissions(fieldDef, parent, args, context)
	if not allowed then
		return false, nil, ErrorHandler.Create(
			permErr or "Permission denied.",
			Codes.PERMISSION_DENIED,
			info.Path,
			info.FieldNode
		)
	end

	if type(fieldDef.Resolve) == "function" then
		local ok, result = pcall(fieldDef.Resolve, parent, args, context, info)
		if not ok then
			return false, nil, ErrorHandler.FromResolverException(result, info.Path, info.FieldNode, exposeInternalErrors)
		end
		return true, result, nil
	end

	local defaultVal = Resolver.DefaultResolve(parent, fieldDef.Name, info.FieldName)
	return true, defaultVal, nil
end

return Resolver
