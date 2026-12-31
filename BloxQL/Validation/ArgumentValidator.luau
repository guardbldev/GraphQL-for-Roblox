--!strict
--[[
	BloxQL.Validation.ArgumentValidator
	Validates and coerces GraphQL arguments, input objects, lists, enums, scalars, and variables.
]]

local BloxQLRoot = script.Parent.Parent
local ListType = require(BloxQLRoot:WaitForChild("Types"):WaitForChild("ListType"))
local ErrorHandler = require(BloxQLRoot:WaitForChild("Execution"):WaitForChild("ErrorHandler"))

local ArgumentValidator = {}
local Codes = ErrorHandler.Codes

local function clonePathWith(path: { string | number }?, seg: string | number): { string | number }
	local copy: { string | number } = {}
	if path then
		for i, v in ipairs(path) do
			copy[i] = v
		end
	end
	table.insert(copy, seg)
	return copy
end

function ArgumentValidator.CoerceRuntimeValue(
	typeRef: ListType.TypeRef,
	value: any,
	schema: any,
	label: string
): (boolean, any, string?, string?)
	if typeRef.Kind == "NonNull" then
		if value == nil then
			return false, nil, string.format("Expected non-null value for %s (%s).", label, ListType.Format(typeRef)), Codes.INVALID_ARGUMENT_TYPE
		end
		return ArgumentValidator.CoerceRuntimeValue(typeRef.OfType, value, schema, label)
	end

	if value == nil then
		return true, nil, nil, nil
	end

	if typeRef.Kind == "List" then
		if type(value) ~= "table" then
			-- GraphQL list coercion: single item coerced to 1-element list if valid, or reject non-array?
			local okItem, coercedItem, itemErr, itemCode = ArgumentValidator.CoerceRuntimeValue(typeRef.OfType, value, schema, label .. "[0]")
			if okItem then
				return true, { coercedItem }, nil, nil
			end
			return false, nil, itemErr or string.format("Expected List for %s.", label), itemCode or Codes.INVALID_ARGUMENT_TYPE
		end
		local listOut = {}
		for i, item in ipairs(value) do
			local okItem, coercedItem, itemErr, itemCode = ArgumentValidator.CoerceRuntimeValue(typeRef.OfType, item, schema, string.format("%s[%d]", label, i))
			if not okItem then
				return false, nil, itemErr, itemCode
			end
			listOut[i] = coercedItem
		end
		return true, listOut, nil, nil
	end

	local baseType = schema:GetType(typeRef.Name)
	if not baseType then
		return false, nil, string.format("Unknown type '%s' for %s.", typeRef.Name, label), Codes.UNKNOWN_TYPE
	end

	if baseType.Kind == "Scalar" then
		local ok, coerced, errMsg = baseType.ParseValue(value)
		if not ok then
			return false, nil, errMsg or string.format("Invalid %s value for %s.", baseType.Name, label), Codes.INVALID_SCALAR_VALUE
		end
		return true, coerced, nil, nil
	elseif baseType.Kind == "Enum" then
		local ok, coerced, errMsg = baseType:ParseValue(value)
		if not ok then
			return false, nil, errMsg or string.format("Invalid Enum '%s' value for %s.", baseType.Name, label), Codes.INVALID_ENUM_VALUE
		end
		return true, coerced, nil, nil
	elseif baseType.Kind == "InputObject" then
		if type(value) ~= "table" then
			return false, nil, string.format("Expected InputObject '%s' table for %s, got %s.", baseType.Name, label, typeof(value)), Codes.INVALID_INPUT_OBJECT
		end
		local outObj: { [string]: any } = {}
		for k in pairs(value) do
			if baseType.Fields[k] == nil then
				return false, nil, string.format("Unknown field '%s' on InputObject '%s'.", tostring(k), baseType.Name), Codes.INVALID_INPUT_OBJECT
			end
		end
		for _, fieldName in ipairs(baseType.FieldOrder) do
			local fDef = baseType.Fields[fieldName]
			local okRef, fRef, _, refErr = schema.Registry:ResolveTypeRef(fDef.Type)
			if not okRef or not fRef then
				return false, nil, refErr or "Invalid input field type", Codes.UNKNOWN_TYPE
			end
			local rawFieldVal = value[fieldName]
			if rawFieldVal == nil and fDef.HasDefault then
				rawFieldVal = fDef.DefaultValue
			end
			if rawFieldVal == nil and (fDef.Required or fRef.Kind == "NonNull") then
				return false, nil, string.format("Missing required field '%s.%s'.", baseType.Name, fieldName), Codes.MISSING_REQUIRED_ARGUMENT
			end
			if rawFieldVal ~= nil then
				local okField, coercedField, fErr, fCode = ArgumentValidator.CoerceRuntimeValue(fRef, rawFieldVal, schema, label .. "." .. fieldName)
				if not okField then
					return false, nil, fErr, fCode
				end
				outObj[fieldName] = coercedField
			end
		end
		return true, outObj, nil, nil
	end

	return false, nil, string.format("Type '%s' cannot be used as an input type.", typeRef.Name), Codes.INVALID_VARIABLE_TYPE
end

function ArgumentValidator.CoerceASTValue(
	typeRef: ListType.TypeRef,
	astNode: any,
	schema: any,
	varDefs: { [string]: any },
	variables: { [string]: any }?,
	label: string
): (boolean, any, string?, string?)
	if astNode.Kind == "Variable" then
		local varName = astNode.Name.Value
		local varDef = varDefs[varName]
		if not varDef then
			return false, nil, string.format("Variable '$%s' is not defined.", varName), Codes.UNKNOWN_VARIABLE
		end
		local okVarType, varTypeRef = schema.Registry:ResolveTypeRef(varDef.Type)
		if not okVarType or not varTypeRef then
			return false, nil, string.format("Unknown type for variable '$%s'.", varName), Codes.UNKNOWN_TYPE
		end
		local effectiveVarType = varTypeRef
		-- If variable has a default value and location is NonNull, GraphQL treats usage as compatible if inner matches
		if varDef.DefaultValue ~= nil and typeRef.Kind == "NonNull" and varTypeRef.Kind ~= "NonNull" then
			effectiveVarType = ListType.NonNull(varTypeRef)
		end
		if not ListType.IsTypeCompatible(effectiveVarType, typeRef) then
			return false, nil, string.format(
				"Variable '$%s' of type '%s' cannot be used in position expecting '%s'.",
				varName,
				ListType.Format(varTypeRef),
				ListType.Format(typeRef)
			), Codes.INVALID_VARIABLE_TYPE
		end
		local runtimeVal = if variables then variables[varName] else nil
		if runtimeVal == nil and varDef.CoercedDefault ~= nil then
			runtimeVal = varDef.CoercedDefault
		end
		if runtimeVal == nil and typeRef.Kind == "NonNull" then
			return false, nil, string.format("Variable '$%s' is required for %s but no value was provided.", varName, label), Codes.MISSING_REQUIRED_VARIABLE
		end
		if runtimeVal == nil then
			return true, nil, nil, nil
		end
		return ArgumentValidator.CoerceRuntimeValue(typeRef, runtimeVal, schema, label)
	end

	if astNode.Kind == "NullValue" then
		if typeRef.Kind == "NonNull" then
			return false, nil, string.format("Expected non-null value for %s (%s), got null.", label, ListType.Format(typeRef)), Codes.INVALID_ARGUMENT_TYPE
		end
		return true, nil, nil, nil
	end

	if typeRef.Kind == "NonNull" then
		return ArgumentValidator.CoerceASTValue(typeRef.OfType, astNode, schema, varDefs, variables, label)
	end

	if typeRef.Kind == "List" then
		if astNode.Kind == "ListValue" then
			local outList = {}
			for i, itemNode in ipairs(astNode.Values) do
				local okItem, coercedItem, itemErr, itemCode = ArgumentValidator.CoerceASTValue(typeRef.OfType, itemNode, schema, varDefs, variables, string.format("%s[%d]", label, i))
				if not okItem then
					return false, nil, itemErr, itemCode
				end
				outList[i] = coercedItem
			end
			return true, outList, nil, nil
		else
			-- GraphQL single-item list coercion
			local okItem, coercedItem, itemErr, itemCode = ArgumentValidator.CoerceASTValue(typeRef.OfType, astNode, schema, varDefs, variables, label .. "[0]")
			if not okItem then
				return false, nil, itemErr, itemCode
			end
			return true, { coercedItem }, nil, nil
		end
	end

	local baseType = schema:GetType(typeRef.Name)
	if not baseType then
		return false, nil, string.format("Unknown type '%s'.", typeRef.Name), Codes.UNKNOWN_TYPE
	end

	if baseType.Kind == "Scalar" then
		local ok, coerced, errMsg = baseType.ParseLiteral(astNode)
		if not ok then
			return false, nil, errMsg or string.format("Invalid %s literal for %s.", baseType.Name, label), Codes.INVALID_SCALAR_VALUE
		end
		return true, coerced, nil, nil
	elseif baseType.Kind == "Enum" then
		local ok, coerced, errMsg = baseType:ParseLiteral(astNode)
		if not ok then
			return false, nil, errMsg or string.format("Invalid Enum '%s' literal for %s.", baseType.Name, label), Codes.INVALID_ENUM_VALUE
		end
		return true, coerced, nil, nil
	elseif baseType.Kind == "InputObject" then
		if astNode.Kind ~= "ObjectValue" then
			return false, nil, string.format("Expected InputObject '%s' literal for %s, got %s.", baseType.Name, label, tostring(astNode.Kind)), Codes.INVALID_INPUT_OBJECT
		end
		local seenFields: { [string]: boolean } = {}
		local outObj: { [string]: any } = {}
		for _, fieldNode in ipairs(astNode.Fields) do
			local fName = fieldNode.Name.Value
			if seenFields[fName] then
				return false, nil, string.format("Duplicate input field '%s' on '%s'.", fName, baseType.Name), Codes.INVALID_INPUT_OBJECT
			end
			seenFields[fName] = true
			local fDef = baseType.Fields[fName]
			if not fDef then
				return false, nil, string.format("Unknown field '%s' on InputObject '%s'.", fName, baseType.Name), Codes.INVALID_INPUT_OBJECT
			end
			local okRef, fRef, _, refErr = schema.Registry:ResolveTypeRef(fDef.Type)
			if not okRef or not fRef then
				return false, nil, refErr or "Invalid input field type", Codes.UNKNOWN_TYPE
			end
			local okVal, coercedVal, valErr, valCode = ArgumentValidator.CoerceASTValue(fRef, fieldNode.Value, schema, varDefs, variables, label .. "." .. fName)
			if not okVal then
				return false, nil, valErr, valCode
			end
			outObj[fName] = coercedVal
		end
		for _, fieldName in ipairs(baseType.FieldOrder) do
			if not seenFields[fieldName] then
				local fDef = baseType.Fields[fieldName]
				local okRef, fRef = schema.Registry:ResolveTypeRef(fDef.Type)
				if fDef.HasDefault then
					outObj[fieldName] = fDef.DefaultValue
				elseif fDef.Required or (okRef and fRef and fRef.Kind == "NonNull") then
					return false, nil, string.format("Missing required field '%s.%s'.", baseType.Name, fieldName), Codes.MISSING_REQUIRED_ARGUMENT
				end
			end
		end
		return true, outObj, nil, nil
	end

	return false, nil, string.format("Type '%s' is not an input type.", typeRef.Name), Codes.INVALID_VARIABLE_TYPE
end

function ArgumentValidator.ValidateAndPrepareVariables(
	operationNode: any,
	rawVariables: { [string]: any }?,
	schema: any,
	config: any,
	errors: { ErrorHandler.BloxQLError }
): ({ [string]: any }, { [string]: any })
	local varDefsMap: { [string]: any } = {}
	local preparedValues: { [string]: any } = {}
	local vars = if type(rawVariables) == "table" then rawVariables else {}

	local varList = operationNode.VariableDefinitions or {}
	if config and config.MaxVariables and #varList > config.MaxVariables then
		table.insert(errors, ErrorHandler.Create(
			string.format("Operation defines %d variables, exceeding limit of %d.", #varList, config.MaxVariables),
			Codes.INVALID_QUERY_STRUCTURE,
			nil,
			operationNode
		))
		return varDefsMap, preparedValues
	end

	for _, varDefNode in ipairs(varList) do
		local varName = varDefNode.Variable.Name.Value
		if varDefsMap[varName] then
			table.insert(errors, ErrorHandler.Create(
				string.format("Duplicate variable definition '$%s'.", varName),
				Codes.INVALID_QUERY_STRUCTURE,
				nil,
				varDefNode
			))
		else
			local okRef, typeRef, _, refErr = schema.Registry:ResolveTypeRef(varDefNode.Type)
			if not okRef or not typeRef then
				table.insert(errors, ErrorHandler.Create(
					refErr or string.format("Unknown type for variable '$%s'.", varName),
					Codes.UNKNOWN_TYPE,
					nil,
					varDefNode.Type
				))
			else
				local baseName = ListType.GetNamedTypeName(typeRef)
				if not schema.Registry:IsInputType(baseName) then
					table.insert(errors, ErrorHandler.Create(
						string.format("Variable '$%s' cannot have non-input type '%s'.", varName, ListType.Format(typeRef)),
						Codes.INVALID_VARIABLE_TYPE,
						nil,
						varDefNode.Type
					))
				else
					local coercedDefault: any = nil
					local defaultOk = true
					if varDefNode.DefaultValue ~= nil then
						local dOk, dVal, dErr, dCode = ArgumentValidator.CoerceASTValue(typeRef, varDefNode.DefaultValue, schema, {}, nil, "$" .. varName .. " default")
						if not dOk then
							defaultOk = false
							table.insert(errors, ErrorHandler.Create(
								dErr or string.format("Invalid default value for variable '$%s'.", varName),
								dCode or Codes.INVALID_VARIABLE_TYPE,
								nil,
								varDefNode.DefaultValue
							))
						else
							coercedDefault = dVal
						end
					end

					varDefsMap[varName] = {
						Node = varDefNode,
						Type = varDefNode.Type,
						TypeRef = typeRef,
						DefaultValue = varDefNode.DefaultValue,
						CoercedDefault = coercedDefault,
					}

					if defaultOk then
						local supplied = vars[varName]
						if supplied == nil then
							if coercedDefault ~= nil then
								preparedValues[varName] = coercedDefault
							elseif typeRef.Kind == "NonNull" then
								table.insert(errors, ErrorHandler.Create(
									string.format("Variable '$%s' of required type '%s' was not provided.", varName, ListType.Format(typeRef)),
									Codes.MISSING_REQUIRED_VARIABLE,
									nil,
									varDefNode
								))
							end
						else
							local vOk, coercedVar, vErr, vCode = ArgumentValidator.CoerceRuntimeValue(typeRef, supplied, schema, "$" .. varName)
							if not vOk then
								table.insert(errors, ErrorHandler.Create(
									vErr or string.format("Invalid value for variable '$%s'.", varName),
									if vCode == Codes.INVALID_SCALAR_VALUE then Codes.INVALID_VARIABLE_TYPE else (vCode or Codes.INVALID_VARIABLE_TYPE),
									nil,
									varDefNode
								))
							else
								preparedValues[varName] = coercedVar
							end
						end
					end
				end
			end
		end
	end

	return varDefsMap, preparedValues
end

function ArgumentValidator.ValidateFieldArguments(
	fieldDef: any,
	fieldNode: any,
	schema: any,
	varDefs: { [string]: any },
	preparedVariables: { [string]: any },
	path: { string | number },
	errors: { ErrorHandler.BloxQLError }
): { [string]: any }
	local coercedArgs: { [string]: any } = {}
	local seenArgs: { [string]: boolean } = {}
	local definedArgs = fieldDef.Arguments or {}

	for _, argNode in ipairs(fieldNode.Arguments or {}) do
		local argName = argNode.Name.Value
		if seenArgs[argName] then
			table.insert(errors, ErrorHandler.Create(
				string.format("Duplicate argument '%s' on field '%s'.", argName, fieldDef.Name),
				Codes.INVALID_ARGUMENT_TYPE,
				clonePathWith(path, argName),
				argNode
			))
		else
			seenArgs[argName] = true
			local argDef = definedArgs[argName]
			if not argDef then
				table.insert(errors, ErrorHandler.Create(
					string.format("Unknown argument '%s' on field '%s'.", argName, fieldDef.Name),
					Codes.UNKNOWN_ARGUMENT,
					path,
					argNode
				))
			else
				local okRef, argTypeRef, _, refErr = schema.Registry:ResolveTypeRef(argDef.Type)
				if not okRef or not argTypeRef then
					table.insert(errors, ErrorHandler.Create(
						refErr or string.format("Unknown type for argument '%s'.", argName),
						Codes.UNKNOWN_TYPE,
						path,
						argNode
					))
				else
					local effectiveRef = if argDef.Required and argTypeRef.Kind ~= "NonNull" then ListType.NonNull(argTypeRef) else argTypeRef
					local okVal, val, errMsg, errCode = ArgumentValidator.CoerceASTValue(
						effectiveRef,
						argNode.Value,
						schema,
						varDefs,
						preparedVariables,
						string.format("argument '%s' on '%s'", argName, fieldDef.Name)
					)
					if not okVal then
						table.insert(errors, ErrorHandler.Create(
							errMsg or string.format("Invalid value for argument '%s'.", argName),
							errCode or Codes.INVALID_ARGUMENT_TYPE,
							path,
							argNode.Value
						))
					else
						coercedArgs[argName] = val
					end
				end
			end
		end
	end

	-- Apply defaults and enforce missing required arguments
	for _, argName in ipairs(fieldDef.ArgumentOrder or {}) do
		if not seenArgs[argName] then
			local argDef = definedArgs[argName]
			if argDef.HasDefault then
				coercedArgs[argName] = argDef.DefaultValue
			elseif argDef.Required then
				table.insert(errors, ErrorHandler.Create(
					string.format("Missing required argument '%s' on field '%s'.", argName, fieldDef.Name),
					Codes.MISSING_REQUIRED_ARGUMENT,
					path,
					fieldNode
				))
			end
		end
	end

	return coercedArgs
end

return ArgumentValidator
