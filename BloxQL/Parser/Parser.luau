--!strict
--[[
	BloxQL.Parser.Parser
	Recursive-descent GraphQL parser producing a typed AST.
]]

local Token = require(script.Parent:WaitForChild("Token"))
local Lexer = require(script.Parent:WaitForChild("Lexer"))
local AST = require(script.Parent:WaitForChild("AST"))

export type ParseError = {
	Message: string,
	Code: string,
	Locations: { { Line: number, Column: number } },
}

local Parser = {}
local K = Token.Kinds

function Parser.Parse(source: string): (AST.ASTNode?, { ParseError })
	local tokens, lexErrors = Lexer.Tokenize(source)
	if #lexErrors > 0 then
		return nil, lexErrors
	end

	local cursor = 2 -- skip SOF
	local count = #tokens
	local errors: { ParseError } = {}

	local function current(): Token.Token
		if cursor > count then
			return tokens[count]
		end
		return tokens[cursor]
	end

	local function lookahead(offset: number): Token.Token
		local idx = cursor + offset
		if idx > count then
			return tokens[count]
		end
		return tokens[idx]
	end

	local function advance(): Token.Token
		local tok = current()
		if cursor < count then
			cursor += 1
		end
		return tok
	end

	local function skip(kind: Token.TokenKind): Token.Token?
		if current().Kind == kind then
			return advance()
		end
		return nil
	end

	local function syntaxError(message: string, tok: Token.Token?)
		local t = tok or current()
		table.insert(errors, {
			Message = message,
			Code = "SYNTAX_ERROR",
			Locations = { { Line = t.Line, Column = t.Column } },
		})
		error("__BLOXQL_PARSE_ABORT__")
	end

	local function expectToken(kind: Token.TokenKind, expectedLabel: string?): Token.Token
		local tok = current()
		if tok.Kind == kind then
			return advance()
		end
		syntaxError(
			string.format("Expected %s, found %s at line %d, column %d.", expectedLabel or kind, Token.Describe(tok), tok.Line, tok.Column),
			tok
		)
		return tok
	end

	local function expectKeyword(keyword: string): Token.Token
		local tok = current()
		if tok.Kind == K.NAME and tok.Value == keyword then
			return advance()
		end
		syntaxError(
			string.format("Expected %q, found %s at line %d, column %d.", keyword, Token.Describe(tok), tok.Line, tok.Column),
			tok
		)
		return tok
	end

	local function parseName(): AST.ASTNode
		local tok = expectToken(K.NAME, "Name")
		return AST.Name(tok.Value, tok)
	end

	local parseValue: (isConst: boolean) -> AST.ASTNode
	local parseSelectionSet: () -> AST.ASTNode
	local parseDirectives: (isConst: boolean) -> { AST.ASTNode }

	local function parseArguments(isConst: boolean): { AST.ASTNode }
		local args: { AST.ASTNode } = {}
		if current().Kind ~= K.PAREN_L then
			return args
		end
		expectToken(K.PAREN_L, "(")
		if current().Kind == K.PAREN_R then
			syntaxError(string.format("Empty argument list '()' at line %d, column %d.", current().Line, current().Column))
		end
		while current().Kind ~= K.PAREN_R and current().Kind ~= K.EOF do
			local argTok = current()
			local argName = parseName()
			expectToken(K.COLON, ":")
			local argValue = parseValue(isConst)
			table.insert(args, AST.Argument(argName, argValue, argTok))
		end
		expectToken(K.PAREN_R, ")")
		return args
	end

	parseDirectives = function(isConst: boolean): { AST.ASTNode }
		local directives: { AST.ASTNode } = {}
		while current().Kind == K.AT do
			local startTok = advance()
			local nameNode = parseName()
			local args = parseArguments(isConst)
			table.insert(directives, AST.Directive(nameNode, args, startTok))
		end
		return directives
	end

	local function parseList(isConst: boolean): AST.ASTNode
		local startTok = expectToken(K.BRACKET_L, "[")
		local values: { AST.ASTNode } = {}
		while current().Kind ~= K.BRACKET_R and current().Kind ~= K.EOF do
			table.insert(values, parseValue(isConst))
		end
		expectToken(K.BRACKET_R, "]")
		return AST.ListValue(values, startTok)
	end

	local function parseObject(isConst: boolean): AST.ASTNode
		local startTok = expectToken(K.BRACE_L, "{")
		local fields: { AST.ASTNode } = {}
		while current().Kind ~= K.BRACE_R and current().Kind ~= K.EOF do
			local fieldTok = current()
			local nameNode = parseName()
			expectToken(K.COLON, ":")
			local valNode = parseValue(isConst)
			table.insert(fields, AST.ObjectField(nameNode, valNode, fieldTok))
		end
		expectToken(K.BRACE_R, "}")
		return AST.ObjectValue(fields, startTok)
	end

	parseValue = function(isConst: boolean): AST.ASTNode
		local tok = current()
		local k = tok.Kind
		if k == K.BRACKET_L then
			return parseList(isConst)
		elseif k == K.BRACE_L then
			return parseObject(isConst)
		elseif k == K.INT then
			advance()
			return AST.IntValue(tok.Value, tok)
		elseif k == K.FLOAT then
			advance()
			return AST.FloatValue(tok.Value, tok)
		elseif k == K.STRING then
			advance()
			return AST.StringValue(tok.Value, false, tok)
		elseif k == K.BLOCK_STRING then
			advance()
			return AST.StringValue(tok.Value, true, tok)
		elseif k == K.NAME then
			advance()
			if tok.Value == "true" then
				return AST.BooleanValue(true, tok)
			elseif tok.Value == "false" then
				return AST.BooleanValue(false, tok)
			elseif tok.Value == "null" then
				return AST.NullValue(tok)
			else
				return AST.EnumValue(tok.Value, tok)
			end
		elseif k == K.DOLLAR then
			if isConst then
				syntaxError(string.format("Unexpected variable '$%s' in constant value at line %d, column %d.", lookahead(1).Value, tok.Line, tok.Column), tok)
			end
			advance()
			local varName = parseName()
			return AST.Variable(varName, tok)
		else
			syntaxError(string.format("Unexpected token %s while parsing value at line %d, column %d.", Token.Describe(tok), tok.Line, tok.Column), tok)
			return AST.NullValue(tok)
		end
	end

	local function parseTypeReference(): AST.ASTNode
		local startTok = current()
		local typeNode: AST.ASTNode
		if skip(K.BRACKET_L) then
			local inner = parseTypeReference()
			expectToken(K.BRACKET_R, "]")
			typeNode = AST.ListType(inner, startTok)
		else
			local nameNode = parseName()
			typeNode = AST.NamedType(nameNode, startTok)
		end
		if skip(K.BANG) then
			typeNode = AST.NonNullType(typeNode, startTok)
		end
		return typeNode
	end

	local function parseVariableDefinitions(): { AST.ASTNode }
		local varDefs: { AST.ASTNode } = {}
		if current().Kind ~= K.PAREN_L then
			return varDefs
		end
		expectToken(K.PAREN_L, "(")
		if current().Kind == K.PAREN_R then
			syntaxError(string.format("Empty variable definitions '()' at line %d, column %d.", current().Line, current().Column))
		end
		while current().Kind ~= K.PAREN_R and current().Kind ~= K.EOF do
			local startTok = current()
			expectToken(K.DOLLAR, "$")
			local nameNode = parseName()
			local varNode = AST.Variable(nameNode, startTok)
			expectToken(K.COLON, ":")
			local typeNode = parseTypeReference()
			local defaultValue: AST.ASTNode? = nil
			if skip(K.EQUALS) then
				defaultValue = parseValue(true)
			end
			table.insert(varDefs, AST.VariableDefinition(varNode, typeNode, defaultValue, startTok))
		end
		expectToken(K.PAREN_R, ")")
		return varDefs
	end

	local function parseField(): AST.ASTNode
		local startTok = current()
		local firstName = parseName()
		local alias: AST.ASTNode? = nil
		local nameNode = firstName

		if skip(K.COLON) then
			alias = firstName
			nameNode = parseName()
		end

		local args = parseArguments(false)
		local directives = parseDirectives(false)
		local selSet: AST.ASTNode? = nil
		if current().Kind == K.BRACE_L then
			selSet = parseSelectionSet()
		end

		return AST.Field(alias, nameNode, args, directives, selSet, startTok)
	end

	local function parseFragment(): AST.ASTNode
		local startTok = expectToken(K.SPREAD, "...")
		local hasTypeCondition = current().Kind == K.NAME and current().Value == "on"
		if not hasTypeCondition and current().Kind == K.NAME then
			local fragName = parseName()
			local directives = parseDirectives(false)
			return AST.FragmentSpread(fragName, directives, startTok)
		end
		local typeCond: AST.ASTNode? = nil
		if hasTypeCondition then
			advance() -- 'on'
			local typeName = parseName()
			typeCond = AST.NamedType(typeName, startTok)
		end
		local directives = parseDirectives(false)
		local selSet = parseSelectionSet()
		return AST.InlineFragment(typeCond, directives, selSet, startTok)
	end

	local function parseSelection(): AST.ASTNode
		if current().Kind == K.SPREAD then
			return parseFragment()
		end
		return parseField()
	end

	parseSelectionSet = function(): AST.ASTNode
		local startTok = expectToken(K.BRACE_L, "{")
		local selections: { AST.ASTNode } = {}
		if current().Kind == K.BRACE_R then
			syntaxError(string.format("Selection set cannot be empty at line %d, column %d.", startTok.Line, startTok.Column), startTok)
		end
		while current().Kind ~= K.BRACE_R and current().Kind ~= K.EOF do
			table.insert(selections, parseSelection())
		end
		expectToken(K.BRACE_R, "}")
		return AST.SelectionSet(selections, startTok)
	end

	local function parseOperationDefinition(): AST.ASTNode
		local startTok = current()
		if startTok.Kind == K.BRACE_L then
			local selSet = parseSelectionSet()
			return AST.OperationDefinition("query", nil, {}, {}, selSet, startTok)
		end

		local opTok = expectToken(K.NAME, "operation type ('query' or 'mutation')")
		local op = opTok.Value
		if op ~= "query" and op ~= "mutation" then
			if op == "subscription" then
				syntaxError(string.format("Subscriptions are not supported in BloxQL (line %d, column %d).", opTok.Line, opTok.Column), opTok)
			else
				syntaxError(string.format("Unexpected operation keyword %q at line %d, column %d.", op, opTok.Line, opTok.Column), opTok)
			end
		end

		local opName: AST.ASTNode? = nil
		if current().Kind == K.NAME then
			opName = parseName()
		end

		local varDefs = parseVariableDefinitions()
		local directives = parseDirectives(false)
		local selSet = parseSelectionSet()

		return AST.OperationDefinition(op, opName, varDefs, directives, selSet, startTok)
	end

	local function parseFragmentDefinition(): AST.ASTNode
		local startTok = expectKeyword("fragment")
		local fragName = parseName()
		if fragName.Value == "on" then
			syntaxError(string.format("Fragment name cannot be 'on' at line %d, column %d.", startTok.Line, startTok.Column), startTok)
		end
		expectKeyword("on")
		local typeName = parseName()
		local typeCond = AST.NamedType(typeName, startTok)
		local directives = parseDirectives(false)
		local selSet = parseSelectionSet()
		return AST.FragmentDefinition(fragName, typeCond, directives, selSet, startTok)
	end

	local function parseDefinition(): AST.ASTNode
		local tok = current()
		if tok.Kind == K.BRACE_L then
			return parseOperationDefinition()
		elseif tok.Kind == K.NAME then
			if tok.Value == "fragment" then
				return parseFragmentDefinition()
			else
				return parseOperationDefinition()
			end
		end
		syntaxError(string.format("Unexpected token %s at top level (line %d, column %d).", Token.Describe(tok), tok.Line, tok.Column), tok)
		return AST.Document({}, tok)
	end

	local ok, err = pcall(function()
		if current().Kind == K.EOF then
			syntaxError("Query document cannot be empty.", current())
		end
		local definitions: { AST.ASTNode } = {}
		while current().Kind ~= K.EOF do
			table.insert(definitions, parseDefinition())
		end
		local doc = AST.Document(definitions, tokens[2])
		return doc
	end)

	if not ok then
		if type(err) == "string" and string.find(err, "__BLOXQL_PARSE_ABORT__", 1, true) then
			return nil, errors
		end
		return nil, {
			{
				Message = "Internal parser error: " .. tostring(err),
				Code = "PARSE_ERROR",
				Locations = { { Line = current().Line, Column = current().Column } },
			},
		}
	end

	local definitions: { AST.ASTNode } = {}
	-- Re-run or capture doc cleanly: pcall returns (ok, result)
	return err :: AST.ASTNode, errors
end

return Parser
