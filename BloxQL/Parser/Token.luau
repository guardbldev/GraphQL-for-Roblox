--!strict
--[[
	BloxQL.Parser.Token
	Token definitions for the BloxQL GraphQL-inspired lexer.
]]

export type TokenKind =
	"SOF"
	| "EOF"
	| "BANG"
	| "DOLLAR"
	| "AMP"
	| "PAREN_L"
	| "PAREN_R"
	| "SPREAD"
	| "COLON"
	| "EQUALS"
	| "AT"
	| "BRACKET_L"
	| "BRACKET_R"
	| "BRACE_L"
	| "PIPE"
	| "BRACE_R"
	| "NAME"
	| "INT"
	| "FLOAT"
	| "STRING"
	| "BLOCK_STRING"

export type Token = {
	Kind: TokenKind,
	Value: string,
	Line: number,
	Column: number,
	Start: number,
	End: number,
}

local Token = {}

Token.Kinds = {
	SOF = "SOF" :: TokenKind,
	EOF = "EOF" :: TokenKind,
	BANG = "BANG" :: TokenKind,
	DOLLAR = "DOLLAR" :: TokenKind,
	AMP = "AMP" :: TokenKind,
	PAREN_L = "PAREN_L" :: TokenKind,
	PAREN_R = "PAREN_R" :: TokenKind,
	SPREAD = "SPREAD" :: TokenKind,
	COLON = "COLON" :: TokenKind,
	EQUALS = "EQUALS" :: TokenKind,
	AT = "AT" :: TokenKind,
	BRACKET_L = "BRACKET_L" :: TokenKind,
	BRACKET_R = "BRACKET_R" :: TokenKind,
	BRACE_L = "BRACE_L" :: TokenKind,
	PIPE = "PIPE" :: TokenKind,
	BRACE_R = "BRACE_R" :: TokenKind,
	NAME = "NAME" :: TokenKind,
	INT = "INT" :: TokenKind,
	FLOAT = "FLOAT" :: TokenKind,
	STRING = "STRING" :: TokenKind,
	BLOCK_STRING = "BLOCK_STRING" :: TokenKind,
}

function Token.new(kind: TokenKind, value: string, line: number, column: number, startPos: number, endPos: number): Token
	return {
		Kind = kind,
		Value = value,
		Line = line,
		Column = column,
		Start = startPos,
		End = endPos,
	}
end

function Token.Describe(token: Token): string
	if token.Value ~= "" then
		return string.format("%s (%q)", token.Kind, token.Value)
	end
	return token.Kind
end

return Token
