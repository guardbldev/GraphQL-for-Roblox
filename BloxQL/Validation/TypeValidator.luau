--!strict
--[[
	BloxQL.Validation.TypeValidator
	Validates AST operations, fragments, selection sets, fields, types, and aliases against Schema.
]]

local BloxQLRoot = script.Parent.Parent
local ListType = require(BloxQLRoot:WaitForChild("Types"):WaitForChild("ListType"))
local ErrorHandler = require(BloxQLRoot:WaitForChild("Execution"):WaitForChild("ErrorHandler"))
local ArgumentValidator = require(script.Parent:WaitForChild("ArgumentValidator"))

local TypeValidator = {}
local Codes = ErrorHandler.Codes

local function clonePathWith(path: { string | number }, seg: string): { string | number }
	local copy: { string | number } = {}
	for i, v in ipairs(path) do
		copy[i] = v
	end
	table.insert(copy, seg)
	return copy
end

local function getResponseKey(fieldNode: any): string
	if fieldNode.Alias then
		return fieldNode.Alias.Value
	end
	return fieldNode.Name.Value
end

local function validateDirectives(directives: { any }?, errors: { ErrorHandler.BloxQLError }, path: { string | number })
	if not directives then
		return
	end
	for _, dir in ipairs(directives) do
		local name = dir.Name.Value
		if name ~= "include" and name ~= "skip" then
			table.insert(errors, ErrorHandler.Create(
				string.format("Unknown directive '@%s'.", name),
				Codes.INVALID_QUERY_STRUCTURE,
				path,
				dir
			))
		else
			local hasIf = false
			for _, arg in ipairs(dir.Arguments or {}) do
				if arg.Name.Value == "if" then
					hasIf = true
				else
					table.insert(errors, ErrorHandler.Create(
						string.format("Unknown argument '%s' on directive '@%s'.", arg.Name.Value, name),
						Codes.UNKNOWN_ARGUMENT,
						path,
						arg
					))
				end
			end
			if not hasIf then
				table.insert(errors, ErrorHandler.Create(
					string.format("Directive '@%s' is missing required 'if' argument.", name),
					Codes.MISSING_REQUIRED_ARGUMENT,
					path,
					dir
				))
			end
		end
	end
end

function TypeValidator.Validate(
	doc: any,
	schema: any,
	rawVariables: { [string]: any }?,
	config: any,
	operationName: string?
): ({ ErrorHandler.BloxQLError }, any?, { [string]: any }?)
	local errors: { ErrorHandler.BloxQLError } = {}
	local operations: { any } = {}
	local fragments: { [string]: any } = {}
	local opNames: { [string]: boolean } = {}

	for _, def in ipairs(doc.Definitions or {}) do
		if def.Kind == "OperationDefinition" then
			table.insert(operations, def)
			if def.Name then
				local name = def.Name.Value
				if opNames[name] then
					table.insert(errors, ErrorHandler.Create(
						string.format("Duplicate operation name '%s'.", name),
						Codes.INVALID_QUERY_STRUCTURE,
						nil,
						def
					))
				end
				opNames[name] = true
			end
		elseif def.Kind == "FragmentDefinition" then
			local fragName = def.Name.Value
			if fragments[fragName] then
				table.insert(errors, ErrorHandler.Create(
					string.format("Duplicate fragment name '%s'.", fragName),
					Codes.INVALID_QUERY_STRUCTURE,
					nil,
					def
				))
			else
				fragments[fragName] = def
			end
		end
	end

	if #operations == 0 then
		table.insert(errors, ErrorHandler.Create("Document must contain at least one operation.", Codes.INVALID_QUERY_STRUCTURE, nil, doc))
		return errors, nil, nil
	end

	if #operations > 1 then
		for _, op in ipairs(operations) do
			if not op.Name then
				table.insert(errors, ErrorHandler.Create(
					"Anonymous operations cannot be used when multiple operations are present.",
					Codes.INVALID_QUERY_STRUCTURE,
					nil,
					op
				))
			end
		end
	end

	local targetOp: any = nil
	if operationName and operationName ~= "" then
		for _, op in ipairs(operations) do
			if op.Name and op.Name.Value == operationName then
				targetOp = op
				break
			end
		end
		if not targetOp then
			table.insert(errors, ErrorHandler.Create(string.format("Unknown operation '%s'.", operationName), Codes.INVALID_QUERY_STRUCTURE, nil, doc))
			return errors, nil, nil
		end
	else
		targetOp = operations[1]
	end

	local rootType: any = nil
	if targetOp.Operation == "query" then
		rootType = schema:GetQueryType()
		if not rootType then
			table.insert(errors, ErrorHandler.Create("Schema does not define a Query root type.", Codes.MISSING_SCHEMA, nil, targetOp))
			return errors, targetOp, nil
		end
	elseif targetOp.Operation == "mutation" then
		rootType = schema:GetMutationType()
		if not rootType then
			table.insert(errors, ErrorHandler.Create("Schema does not define a Mutation root type.", Codes.MUTATION_NOT_DEFINED, nil, targetOp))
			return errors, targetOp, nil
		end
	else
		table.insert(errors, ErrorHandler.Create(string.format("Unsupported operation '%s'.", tostring(targetOp.Operation)), Codes.INVALID_QUERY_STRUCTURE, nil, targetOp))
		return errors, targetOp, nil
	end

	-- Validate fragment type conditions
	for fragName, fragDef in pairs(fragments) do
		local condName = fragDef.TypeCondition.Name.Value
		local condType = schema:GetType(condName)
		if not condType then
			table.insert(errors, ErrorHandler.Create(
				string.format("Fragment '%s' references unknown type '%s'.", fragName, condName),
				Codes.UNKNOWN_TYPE,
				nil,
				fragDef.TypeCondition
			))
		elseif condType.Kind ~= "Object" then
			table.insert(errors, ErrorHandler.Create(
				string.format("Fragment '%s' cannot target non-object type '%s'.", fragName, condName),
				Codes.INVALID_QUERY_STRUCTURE,
				nil,
				fragDef.TypeCondition
			))
		end
	end

	local varDefsMap, preparedVars = ArgumentValidator.ValidateAndPrepareVariables(targetOp, rawVariables, schema, config, errors)
	validateDirectives(targetOp.Directives, errors, {})

	local validateSelectionSet: (selSet: any, parentType: any, path: { string | number }, activeFrags: { [string]: boolean }, isRootQuery: boolean) -> ()

	local function validateIntrospectionSelection(selSet: any, path: { string | number })
		if not selSet then
			return
		end
		for _, sel in ipairs(selSet.Selections or {}) do
			if sel.Kind == "Field" and sel.SelectionSet then
				validateIntrospectionSelection(sel.SelectionSet, clonePathWith(path, getResponseKey(sel)))
			end
		end
	end

	validateSelectionSet = function(selSet: any, parentType: any, path: { string | number }, activeFrags: { [string]: boolean }, isRootQuery: boolean)
		local responseKeys: { [string]: string } = {}

		for _, sel in ipairs(selSet.Selections or {}) do
			if sel.Kind == "Field" then
				local fieldName = sel.Name.Value
				local respKey = getResponseKey(sel)
				local fieldPath = clonePathWith(path, respKey)
				validateDirectives(sel.Directives, errors, fieldPath)

				if sel.Alias and sel.Alias.Value == "" then
					table.insert(errors, ErrorHandler.Create("Alias name cannot be empty.", Codes.INVALID_ALIAS, fieldPath, sel))
				end

				local prevFieldName = responseKeys[respKey]
				if prevFieldName ~= nil and prevFieldName ~= fieldName then
					table.insert(errors, ErrorHandler.Create(
						string.format("Conflicting alias/response key '%s' for fields '%s' and '%s'.", respKey, prevFieldName, fieldName),
						Codes.INVALID_ALIAS,
						fieldPath,
						sel
					))
				else
					responseKeys[respKey] = fieldName
				end

				-- Built-in GraphQL meta-fields
				if fieldName == "__typename" then
					if sel.SelectionSet ~= nil then
						table.insert(errors, ErrorHandler.Create(
							"Field '__typename' must not have a selection set.",
							Codes.INVALID_NESTED_SELECTION,
							fieldPath,
							sel.SelectionSet
						))
					end
				elseif isRootQuery and (fieldName == "__schema" or fieldName == "__type") then
					if not (config and config.EnableIntrospection) then
						table.insert(errors, ErrorHandler.Create(
							"Schema introspection is disabled in this configuration.",
							Codes.INTROSPECTION_DISABLED,
							fieldPath,
							sel
						))
					elseif not sel.SelectionSet then
						table.insert(errors, ErrorHandler.Create(
							string.format("Introspection field '%s' requires a selection set.", fieldName),
							Codes.MISSING_SELECTION_SET,
							fieldPath,
							sel
						))
					else
						if fieldName == "__type" then
							local hasNameArg = false
							for _, arg in ipairs(sel.Arguments or {}) do
								if arg.Name.Value == "name" then
									hasNameArg = true
								end
							end
							if not hasNameArg then
								table.insert(errors, ErrorHandler.Create(
									"Missing required argument 'name' on '__type'.",
									Codes.MISSING_REQUIRED_ARGUMENT,
									fieldPath,
									sel
								))
							end
						end
						validateIntrospectionSelection(sel.SelectionSet, fieldPath)
					end
				else
					local fieldDef = parentType:GetField(fieldName)
					if not fieldDef then
						table.insert(errors, ErrorHandler.Create(
							string.format("Cannot query field '%s' on type '%s'.", fieldName, parentType.Name),
							Codes.UNKNOWN_FIELD,
							fieldPath,
							sel
						))
					else
						ArgumentValidator.ValidateFieldArguments(
							fieldDef,
							sel,
							schema,
							varDefsMap,
							preparedVars,
							fieldPath,
							errors
						)

						local okRef, typeRef, baseType, refErr = schema.Registry:ResolveTypeRef(fieldDef.Type)
						if not okRef or not typeRef or not baseType then
							table.insert(errors, ErrorHandler.Create(
								refErr or string.format("Unknown return type for '%s.%s'.", parentType.Name, fieldName),
								Codes.UNKNOWN_TYPE,
								fieldPath,
								sel
							))
						elseif baseType.Kind == "Object" then
							if not sel.SelectionSet then
								table.insert(errors, ErrorHandler.Create(
									string.format("Field '%s' of type '%s' must have a selection of subfields.", fieldName, ListType.Format(typeRef)),
									Codes.MISSING_SELECTION_SET,
									fieldPath,
									sel
								))
							else
								validateSelectionSet(sel.SelectionSet, baseType, fieldPath, activeFrags, false)
							end
						else
							-- Scalar or Enum leaf
							if sel.SelectionSet ~= nil then
								table.insert(errors, ErrorHandler.Create(
									string.format("Field '%s' must not have a selection because type '%s' has no subfields.", fieldName, baseType.Name),
									Codes.INVALID_NESTED_SELECTION,
									fieldPath,
									sel.SelectionSet
								))
							end
						end
					end
				end
			elseif sel.Kind == "FragmentSpread" then
				local fragName = sel.Name.Value
				local fragDef = fragments[fragName]
				if not fragDef then
					table.insert(errors, ErrorHandler.Create(
						string.format("Unknown fragment '%s'.", fragName),
						Codes.UNKNOWN_FRAGMENT,
						path,
						sel
					))
				elseif activeFrags[fragName] then
					table.insert(errors, ErrorHandler.Create(
						string.format("Cannot spread fragment '%s' within itself (fragment cycle).", fragName),
						Codes.FRAGMENT_CYCLE,
						path,
						sel
					))
				else
					local condName = fragDef.TypeCondition.Name.Value
					if condName ~= parentType.Name then
						table.insert(errors, ErrorHandler.Create(
							string.format("Fragment '%s' cannot be spread here as objects of type '%s' can never be of type '%s'.", fragName, parentType.Name, condName),
							Codes.INVALID_QUERY_STRUCTURE,
							path,
							sel
						))
					else
						activeFrags[fragName] = true
						validateSelectionSet(fragDef.SelectionSet, parentType, path, activeFrags, isRootQuery)
						activeFrags[fragName] = false
					end
				end
			elseif sel.Kind == "InlineFragment" then
				local targetType = parentType
				if sel.TypeCondition then
					local condName = sel.TypeCondition.Name.Value
					local condType = schema:GetType(condName)
					if not condType then
						table.insert(errors, ErrorHandler.Create(
							string.format("Inline fragment references unknown type '%s'.", condName),
							Codes.UNKNOWN_TYPE,
							path,
							sel.TypeCondition
						))
					elseif condType.Name ~= parentType.Name then
						table.insert(errors, ErrorHandler.Create(
							string.format("Inline fragment on '%s' does not match parent type '%s'.", condName, parentType.Name),
							Codes.INVALID_QUERY_STRUCTURE,
							path,
							sel
						))
					else
						targetType = condType
					end
				end
				validateSelectionSet(sel.SelectionSet, targetType, path, activeFrags, isRootQuery)
			end
		end
	end

	validateSelectionSet(targetOp.SelectionSet, rootType, {}, {}, targetOp.Operation == "query")

	return errors, targetOp, {
		VariableDefs = varDefsMap,
		PreparedVariables = preparedVars,
		Fragments = fragments,
		RootType = rootType,
	}
end

return TypeValidator
