--!strict
--[[
	BloxQL.Validation.QueryComplexity
	Static AST cost analysis: enforces MaxDepth, MaxFields, MaxAliases, and MaxComplexity.
]]

local BloxQLRoot = script.Parent.Parent
local ListType = require(BloxQLRoot:WaitForChild("Types"):WaitForChild("ListType"))
local ErrorHandler = require(BloxQLRoot:WaitForChild("Execution"):WaitForChild("ErrorHandler"))

export type ComplexityMetrics = {
	Depth: number,
	FieldCount: number,
	AliasCount: number,
	Complexity: number,
}

local QueryComplexity = {}
local Codes = ErrorHandler.Codes

local function extractArgsMap(fieldNode: any, variables: { [string]: any }?): { [string]: any }
	local out: { [string]: any } = {}
	for _, arg in ipairs(fieldNode.Arguments or {}) do
		local v = arg.Value
		if v.Kind == "IntValue" or v.Kind == "FloatValue" then
			out[arg.Name.Value] = tonumber(v.Value)
		elseif v.Kind == "StringValue" then
			out[arg.Name.Value] = v.Value
		elseif v.Kind == "BooleanValue" then
			out[arg.Name.Value] = v.Value
		elseif v.Kind == "Variable" and variables then
			out[arg.Name.Value] = variables[v.Name.Value]
		end
	end
	return out
end

function QueryComplexity.Analyze(
	operationNode: any,
	rootType: any,
	schema: any,
	fragments: { [string]: any }?,
	variables: { [string]: any }?,
	config: any
): (ComplexityMetrics, { ErrorHandler.BloxQLError })
	local metrics: ComplexityMetrics = {
		Depth = 0,
		FieldCount = 0,
		AliasCount = 0,
		Complexity = 0,
	}
	local errors: { ErrorHandler.BloxQLError } = {}
	local frags = fragments or {}
	local defaultFieldCost = if config and config.DefaultComplexityPerField then config.DefaultComplexityPerField else 1
	local listMultiplier = if config and config.ListComplexityMultiplier then config.ListComplexityMultiplier else 5

	local function measureSelectionSet(selSet: any, parentType: any, depth: number, visitedFrags: { [string]: boolean }): number
		if not selSet then
			return 0
		end
		if depth > metrics.Depth then
			metrics.Depth = depth
		end

		local totalCost = 0
		for _, sel in ipairs(selSet.Selections or {}) do
			if sel.Kind == "Field" then
				metrics.FieldCount += 1
				if sel.Alias then
					metrics.AliasCount += 1
				end

				local fieldName = sel.Name.Value
				local fieldDef = if parentType and parentType.GetField then parentType:GetField(fieldName) else nil
				local childType: any = nil
				local isList = false

				if fieldDef then
					local okRef, typeRef, baseType = schema.Registry:ResolveTypeRef(fieldDef.Type)
					if okRef and typeRef then
						isList = ListType.IsList(typeRef)
						if baseType and baseType.Kind == "Object" then
							childType = baseType
						end
					end
				end

				local childCost = 0
				if sel.SelectionSet then
					childCost = measureSelectionSet(sel.SelectionSet, childType, depth + 1, visitedFrags)
				end

				local argsMap = extractArgsMap(sel, variables)
				local fieldCost = defaultFieldCost
				if fieldDef and fieldDef.Complexity ~= nil then
					if type(fieldDef.Complexity) == "number" then
						fieldCost = fieldDef.Complexity
					elseif type(fieldDef.Complexity) == "function" then
						local okCost, customCost = pcall(fieldDef.Complexity, argsMap, childCost)
						if okCost and type(customCost) == "number" then
							totalCost += math.max(0, customCost)
							continue
						end
					end
				end

				local mult = 1
				if isList then
					local explicitLimit = argsMap.limit or argsMap.first or argsMap.count
					if type(explicitLimit) == "number" and explicitLimit > 0 then
						mult = math.min(explicitLimit, 100)
					else
						mult = listMultiplier
					end
				end

				totalCost += fieldCost + (childCost * mult)
			elseif sel.Kind == "FragmentSpread" then
				local fragName = sel.Name.Value
				local fragDef = frags[fragName]
				if fragDef and not visitedFrags[fragName] then
					visitedFrags[fragName] = true
					totalCost += measureSelectionSet(fragDef.SelectionSet, parentType, depth, visitedFrags)
					visitedFrags[fragName] = false
				end
			elseif sel.Kind == "InlineFragment" then
				totalCost += measureSelectionSet(sel.SelectionSet, parentType, depth, visitedFrags)
			end
		end

		return totalCost
	end

	metrics.Complexity = measureSelectionSet(operationNode.SelectionSet, rootType, 1, {})

	if config then
		if config.MaxDepth and metrics.Depth > config.MaxDepth then
			table.insert(errors, ErrorHandler.Create(
				string.format("Query depth of %d exceeds maximum allowed depth of %d.", metrics.Depth, config.MaxDepth),
				Codes.MAX_DEPTH_EXCEEDED,
				nil,
				operationNode
			))
		end
		if config.MaxFields and metrics.FieldCount > config.MaxFields then
			table.insert(errors, ErrorHandler.Create(
				string.format("Query selects %d fields, exceeding maximum allowed of %d.", metrics.FieldCount, config.MaxFields),
				Codes.MAX_FIELDS_EXCEEDED,
				nil,
				operationNode
			))
		end
		if config.MaxAliases and metrics.AliasCount > config.MaxAliases then
			table.insert(errors, ErrorHandler.Create(
				string.format("Query uses %d aliases, exceeding maximum allowed of %d.", metrics.AliasCount, config.MaxAliases),
				Codes.MAX_ALIASES_EXCEEDED,
				nil,
				operationNode
			))
		end
		if config.MaxComplexity and metrics.Complexity > config.MaxComplexity then
			table.insert(errors, ErrorHandler.Create(
				string.format("Query complexity score of %d exceeds maximum allowed complexity of %d.", metrics.Complexity, config.MaxComplexity),
				Codes.MAX_COMPLEXITY_EXCEEDED,
				nil,
				operationNode
			))
		end
	end

	return metrics, errors
end

return QueryComplexity
