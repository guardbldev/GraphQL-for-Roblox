--!strict
--[[
	BloxQL.Execution.QueryExecutor
	Executes query selection sets with DataLoader-friendly concurrent field resolution,
	nested recursion, non-null bubbling, introspection, and timeout protection.
]]

local BloxQLRoot = script.Parent.Parent
local ListType = require(BloxQLRoot:WaitForChild("Types"):WaitForChild("ListType"))
local ErrorHandler = require(script.Parent:WaitForChild("ErrorHandler"))
local Resolver = require(script.Parent:WaitForChild("Resolver"))

local QueryExecutor = {}
local Codes = ErrorHandler.Codes
local NON_NULL_ABORT = newproxy(false)

local function clonePathWith(path: { string | number }, seg: string | number): { string | number }
	local copy: { string | number } = table.create(#path + 1)
	for i, v in ipairs(path) do
		copy[i] = v
	end
	copy[#path + 1] = seg
	return copy
end

function QueryExecutor.CollectFields(
	selSet: any,
	parentType: any,
	schema: any,
	fragments: { [string]: any },
	varDefs: { [string]: any },
	preparedVars: { [string]: any }
): { { Key: string, Nodes: { any } } }
	local grouped: { [string]: { any } } = {}
	local order: { string } = {}
	local visitedFrags: { [string]: boolean } = {}

	local function collect(ss: any)
		if not ss then
			return
		end
		for _, sel in ipairs(ss.Selections or {}) do
			if Resolver.ShouldIncludeSelection(sel.Directives, schema, varDefs, preparedVars) then
				if sel.Kind == "Field" then
					local key = if sel.Alias then sel.Alias.Value else sel.Name.Value
					if not grouped[key] then
						grouped[key] = {}
						table.insert(order, key)
					end
					table.insert(grouped[key], sel)
				elseif sel.Kind == "InlineFragment" then
					local cond = sel.TypeCondition
					if not cond or (parentType and cond.Name.Value == parentType.Name) then
						collect(sel.SelectionSet)
					end
				elseif sel.Kind == "FragmentSpread" then
					local fName = sel.Name.Value
					if not visitedFrags[fName] then
						local fragDef = fragments[fName]
						if fragDef and (not parentType or fragDef.TypeCondition.Name.Value == parentType.Name) then
							visitedFrags[fName] = true
							collect(fragDef.SelectionSet)
							visitedFrags[fName] = false
						end
					end
				end
			end
		end
	end

	collect(selSet)

	local out = table.create(#order)
	for _, key in ipairs(order) do
		table.insert(out, { Key = key, Nodes = grouped[key] })
	end
	return out
end

local function projectIntrospectionTable(value: any, selSet: any): any
	if value == nil or not selSet then
		return value
	end
	if type(value) ~= "table" then
		return value
	end
	-- Array detection
	if #value > 0 then
		local arr = {}
		for i, item in ipairs(value) do
			arr[i] = projectIntrospectionTable(item, selSet)
		end
		return arr
	end
	local out: { [string]: any } = {}
	for _, sel in ipairs(selSet.Selections or {}) do
		if sel.Kind == "Field" then
			local respKey = if sel.Alias then sel.Alias.Value else sel.Name.Value
			local fName = sel.Name.Value
			local raw = value[fName]
			if raw == nil and #fName > 0 then
				local alt = string.lower(string.sub(fName, 1, 1)) .. string.sub(fName, 2)
				raw = value[alt]
			end
			if sel.SelectionSet and raw ~= nil then
				out[respKey] = projectIntrospectionTable(raw, sel.SelectionSet)
			else
				out[respKey] = raw
			end
		end
	end
	return out
end

function QueryExecutor.ExecuteSelectionSet(
	selSet: any,
	parentType: any,
	parentValue: any,
	path: { string | number },
	state: any,
	allowParallel: boolean?
): (any, boolean)
	local grouped = QueryExecutor.CollectFields(
		selSet,
		parentType,
		state.Schema,
		state.Fragments,
		state.VariableDefs,
		state.PreparedVariables
	)

	local result: { [string]: any } = {}
	local shouldParallel = if allowParallel ~= nil then allowParallel else (state.Config.ParallelFieldResolution ~= false)
	local nonNullAborted = false

	local function completeValue(
		typeRef: ListType.TypeRef,
		rawValue: any,
		fieldNodes: { any },
		fieldPath: { string | number }
	): any
		if typeRef.Kind == "NonNull" then
			local completed = completeValue(typeRef.OfType, rawValue, fieldNodes, fieldPath)
			if completed == nil then
				table.insert(state.Errors, ErrorHandler.Create(
					string.format("Cannot return null for non-nullable field at '%s'.", table.concat(fieldPath :: { any }, ".")),
					Codes.NON_NULL_VIOLATION,
					fieldPath,
					fieldNodes[1]
				))
				return NON_NULL_ABORT
			end
			return completed
		end

		if rawValue == nil then
			return nil
		end

		if typeRef.Kind == "List" then
			if type(rawValue) ~= "table" then
				table.insert(state.Errors, ErrorHandler.Create(
					"Expected List table value from resolver.",
					Codes.RESOLVER_ERROR,
					fieldPath,
					fieldNodes[1]
				))
				return nil
			end
			local listOut = {}
			for idx, item in ipairs(rawValue) do
				local itemPath = clonePathWith(fieldPath, idx)
				local completedItem = completeValue(typeRef.OfType, item, fieldNodes, itemPath)
				if completedItem == NON_NULL_ABORT then
					return NON_NULL_ABORT
				end
				listOut[idx] = completedItem
			end
			return listOut
		end

		local baseType = state.Schema:GetType(typeRef.Name)
		if not baseType then
			return nil
		end

		if baseType.Kind == "Scalar" then
			local ok, serialized, serErr = baseType.Serialize(rawValue)
			if not ok then
				table.insert(state.Errors, ErrorHandler.Create(
					serErr or string.format("Scalar serialization failed for '%s'.", baseType.Name),
					Codes.RESOLVER_ERROR,
					fieldPath,
					fieldNodes[1]
				))
				return nil
			end
			return serialized
		elseif baseType.Kind == "Enum" then
			local ok, serialized, serErr = baseType:Serialize(rawValue)
			if not ok then
				table.insert(state.Errors, ErrorHandler.Create(
					serErr or string.format("Enum serialization failed for '%s'.", baseType.Name),
					Codes.RESOLVER_ERROR,
					fieldPath,
					fieldNodes[1]
				))
				return nil
			end
			return serialized
		elseif baseType.Kind == "Object" then
			-- Merge selection sets across grouped field nodes
			local mergedSelections = {}
			for _, fn in ipairs(fieldNodes) do
				if fn.SelectionSet then
					for _, subSel in ipairs(fn.SelectionSet.Selections or {}) do
						table.insert(mergedSelections, subSel)
					end
				end
			end
			local mergedSet = { Kind = "SelectionSet", Selections = mergedSelections }
			local subObj, subAborted = QueryExecutor.ExecuteSelectionSet(mergedSet, baseType, rawValue, fieldPath, state, true)
			if subAborted then
				return NON_NULL_ABORT
			end
			return subObj
		end

		return nil
	end

	local function executeEntry(entry: { Key: string, Nodes: { any } })
		if state.Aborted then
			return
		end
		if state.Deadline and os.clock() > state.Deadline then
			state.Aborted = true
			if not state.TimeoutRecorded then
				state.TimeoutRecorded = true
				table.insert(state.Errors, ErrorHandler.Create(
					"Query execution exceeded configured timeout.",
					Codes.EXECUTION_TIMEOUT,
					path,
					entry.Nodes[1]
				))
			end
			return
		end

		local firstNode = entry.Nodes[1]
		local fieldName = firstNode.Name.Value
		local fieldPath = clonePathWith(path, entry.Key)

		-- Built-in meta-fields
		if fieldName == "__typename" then
			result[entry.Key] = parentType.Name
			return
		end

		if state.Operation == "query" and #path == 0 and (fieldName == "__schema" or fieldName == "__type") then
			if not state.Config.EnableIntrospection then
				table.insert(state.Errors, ErrorHandler.Create(
					"Schema introspection is disabled.",
					Codes.INTROSPECTION_DISABLED,
					fieldPath,
					firstNode
				))
				return
			end
			local intro = state.Schema:Introspect(true)
			if fieldName == "__schema" then
				result[entry.Key] = projectIntrospectionTable(intro, firstNode.SelectionSet)
			else
				local targetName: string? = nil
				for _, arg in ipairs(firstNode.Arguments or {}) do
					if arg.Name.Value == "name" then
						if arg.Value.Kind == "StringValue" then
							targetName = arg.Value.Value
						elseif arg.Value.Kind == "Variable" then
							targetName = state.PreparedVariables[arg.Value.Name.Value]
						end
					end
				end
				local found: any = nil
				for _, tInfo in ipairs(intro.types) do
					if tInfo.name == targetName then
						found = tInfo
						break
					end
				end
				result[entry.Key] = projectIntrospectionTable(found, firstNode.SelectionSet)
			end
			return
		end

		local fieldDef = parentType:GetField(fieldName)
		if not fieldDef then
			result[entry.Key] = nil
			return
		end

		local okArgs, args, argErr, argCode = Resolver.CoerceFieldArguments(
			fieldDef,
			firstNode,
			state.Schema,
			state.VariableDefs,
			state.PreparedVariables
		)
		if not okArgs then
			table.insert(state.Errors, ErrorHandler.Create(
				argErr or "Invalid field arguments.",
				argCode or Codes.INVALID_ARGUMENT_TYPE,
				fieldPath,
				firstNode
			))
			result[entry.Key] = nil
			return
		end

		local okRef, typeRef = state.Schema.Registry:ResolveTypeRef(fieldDef.Type)
		if not okRef or not typeRef then
			result[entry.Key] = nil
			return
		end

		local info: Resolver.ResolveInfo = {
			FieldName = fieldName,
			ResponseKey = entry.Key,
			ParentType = parentType,
			ReturnType = typeRef,
			Path = fieldPath,
			Schema = state.Schema,
			Operation = state.Operation,
			FieldNode = firstNode,
		}

		local okResolve, resolved, resolveErr = Resolver.ResolveField(
			fieldDef,
			parentValue,
			args,
			state.Context,
			info,
			state.Config.ExposeInternalErrors == true
		)

		if not okResolve then
			if resolveErr then
				table.insert(state.Errors, resolveErr)
			end
			if typeRef.Kind == "NonNull" then
				nonNullAborted = true
			else
				result[entry.Key] = nil
			end
			return
		end

		local completed = completeValue(typeRef, resolved, entry.Nodes, fieldPath)
		if completed == NON_NULL_ABORT then
			nonNullAborted = true
		else
			result[entry.Key] = completed
		end
	end

	if shouldParallel and #grouped > 1 then
		local remaining = #grouped
		local parentThread: thread? = nil

		for _, entry in ipairs(grouped) do
			task.spawn(function()
				local okCall, errCall = pcall(executeEntry, entry)
				if not okCall then
					table.insert(state.Errors, ErrorHandler.FromResolverException(
						errCall,
						clonePathWith(path, entry.Key),
						entry.Nodes[1],
						state.Config.ExposeInternalErrors == true
					))
				end
				remaining -= 1
				if remaining == 0 and parentThread then
					task.spawn(parentThread)
				end
			end)
		end

		if remaining > 0 then
			parentThread = coroutine.running()
			coroutine.yield()
		end
	else
		for _, entry in ipairs(grouped) do
			executeEntry(entry)
			if nonNullAborted and not state.Config.AllowPartialData then
				break
			end
		end
	end

	if nonNullAborted then
		return nil, true
	end

	return result, false
end

function QueryExecutor.Execute(executionPlan: any): (any, { ErrorHandler.BloxQLError })
	local state = executionPlan
	local data, aborted = QueryExecutor.ExecuteSelectionSet(
		state.OperationNode.SelectionSet,
		state.RootType,
		state.RootValue,
		{},
		state,
		state.Config.ParallelFieldResolution
	)
	if aborted then
		return nil, state.Errors
	end
	return data, state.Errors
end

return QueryExecutor
