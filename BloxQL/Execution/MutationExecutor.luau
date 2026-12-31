--!strict
--[[
	BloxQL.Execution.MutationExecutor
	Executes GraphQL mutations sequentially at root level with strict validation and nested payload resolution.
]]

local ErrorHandler = require(script.Parent:WaitForChild("ErrorHandler"))
local QueryExecutor = require(script.Parent:WaitForChild("QueryExecutor"))

local MutationExecutor = {}

function MutationExecutor.Execute(executionPlan: any): (any, { ErrorHandler.BloxQLError })
	local state = executionPlan
	if state.Operation ~= "mutation" then
		table.insert(state.Errors, ErrorHandler.Create(
			"MutationExecutor cannot execute non-mutation operation.",
			ErrorHandler.Codes.INVALID_QUERY_STRUCTURE
		))
		return nil, state.Errors
	end

	if not state.RootType then
		table.insert(state.Errors, ErrorHandler.Create(
			"Schema does not define a Mutation root type.",
			ErrorHandler.Codes.MUTATION_NOT_DEFINED
		))
		return nil, state.Errors
	end

	-- Root mutation fields MUST execute sequentially (allowParallel = false)
	local data, aborted = QueryExecutor.ExecuteSelectionSet(
		state.OperationNode.SelectionSet,
		state.RootType,
		state.RootValue,
		{},
		state,
		false
	)

	if aborted then
		return nil, state.Errors
	end
	return data, state.Errors
end

return MutationExecutor
