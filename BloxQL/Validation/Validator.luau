--!strict
--[[
	BloxQL.Validation.Validator
	Unified query validation pipeline (Parse -> Type/Argument/Structure Validation -> Complexity Analysis).
]]

local BloxQLRoot = script.Parent.Parent
local Parser = require(BloxQLRoot:WaitForChild("Parser"):WaitForChild("Parser"))
local ErrorHandler = require(BloxQLRoot:WaitForChild("Execution"):WaitForChild("ErrorHandler"))
local TypeValidator = require(script.Parent:WaitForChild("TypeValidator"))
local QueryComplexity = require(script.Parent:WaitForChild("QueryComplexity"))

export type ValidationResult = {
	Valid: boolean,
	Errors: { ErrorHandler.BloxQLError },
	Document: any?,
	Operation: any?,
	PreparedVariables: { [string]: any }?,
	VariableDefs: { [string]: any }?,
	Fragments: { [string]: any }?,
	RootType: any?,
	Metrics: QueryComplexity.ComplexityMetrics?,
}

local Validator = {}

function Validator.Validate(
	queryOrAst: string | any,
	schema: any,
	variables: { [string]: any }?,
	config: any,
	operationName: string?
): ValidationResult
	local doc: any = nil

	if type(queryOrAst) == "string" then
		if config and config.MaxQueryLength and #queryOrAst > config.MaxQueryLength then
			return {
				Valid = false,
				Errors = {
					ErrorHandler.Create(
						string.format("Query length (%d bytes) exceeds maximum limit of %d bytes.", #queryOrAst, config.MaxQueryLength),
						ErrorHandler.Codes.QUERY_TOO_LARGE
					),
				},
			}
		end

		local parsedDoc, parseErrors = Parser.Parse(queryOrAst)
		if #parseErrors > 0 or not parsedDoc then
			return {
				Valid = false,
				Errors = parseErrors,
			}
		end
		doc = parsedDoc
	elseif type(queryOrAst) == "table" and queryOrAst.Kind == "Document" then
		doc = queryOrAst
	else
		return {
			Valid = false,
			Errors = {
				ErrorHandler.Create("Query must be a GraphQL query string or parsed Document AST.", ErrorHandler.Codes.SYNTAX_ERROR),
			},
		}
	end

	local allErrors: { ErrorHandler.BloxQLError } = {}
	local typeErrors, targetOp, meta = TypeValidator.Validate(doc, schema, variables, config, operationName)
	for _, err in ipairs(typeErrors) do
		table.insert(allErrors, err)
	end

	local metrics: QueryComplexity.ComplexityMetrics? = nil
	if targetOp and meta and meta.RootType then
		local computedMetrics, complexityErrors = QueryComplexity.Analyze(
			targetOp,
			meta.RootType,
			schema,
			meta.Fragments,
			meta.PreparedVariables,
			config
		)
		metrics = computedMetrics
		for _, err in ipairs(complexityErrors) do
			table.insert(allErrors, err)
		end
	end

	return {
		Valid = #allErrors == 0,
		Errors = allErrors,
		Document = doc,
		Operation = targetOp,
		PreparedVariables = if meta then meta.PreparedVariables else nil,
		VariableDefs = if meta then meta.VariableDefs else nil,
		Fragments = if meta then meta.Fragments else nil,
		RootType = if meta then meta.RootType else nil,
		Metrics = metrics,
	}
end

return Validator
