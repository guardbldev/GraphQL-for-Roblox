--!strict
--[[
	BloxQL.Parser.Lexer
	Character-by-character GraphQL lexical analyser.
]]

local Token = require(script.Parent:WaitForChild("Token"))

export type LexerError = {
	Message: string,
	Code: string,
	Locations: { { Line: number, Column: number } },
}

local Lexer = {}

local K = Token.Kinds

local function isDigit(byte: number?): boolean
	return byte ~= nil and byte >= 48 and byte <= 57
end

local function isNameStart(byte: number?): boolean
	if byte == nil then
		return false
	end
	return (byte >= 65 and byte <= 90) or (byte >= 97 and byte <= 122) or byte == 95
end

local function isNameContinue(byte: number?): boolean
	if byte == nil then
		return false
	end
	return isNameStart(byte) or isDigit(byte)
end

local function isHexDigit(byte: number?): boolean
	if byte == nil then
		return false
	end
	return isDigit(byte) or (byte >= 65 and byte <= 70) or (byte >= 97 and byte <= 102)
end

local function dedentBlockString(raw: string): string
	local normalized = string.gsub(raw, "\r\n", "\n")
	normalized = string.gsub(normalized, "\r", "\n")
	local lines = string.split(normalized, "\n")
	local commonIndent: number? = nil

	for i = 2, #lines do
		local line = lines[i]
		local indent = 0
		local len = #line
		while indent < len do
			local b = string.byte(line, indent + 1)
			if b == 32 or b == 9 then
				indent += 1
			else
				break
			end
		end
		if indent < len then
			if commonIndent == nil or indent < commonIndent then
				commonIndent = indent
			end
		end
	end

	if commonIndent ~= nil and commonIndent > 0 then
		for i = 2, #lines do
			local line = lines[i]
			if #line >= commonIndent then
				lines[i] = string.sub(line, commonIndent + 1)
			end
		end
	end

	while #lines > 0 and string.match(lines[1], "^[ \t]*$") ~= nil do
		table.remove(lines, 1)
	end
	while #lines > 0 and string.match(lines[#lines], "^[ \t]*$") ~= nil do
		table.remove(lines, #lines)
	end

	return table.concat(lines, "\n")
end

function Lexer.Tokenize(source: string): ({ Token.Token }, { LexerError })
	if type(source) ~= "string" then
		return {}, {
			{
				Message = "Query source must be a string.",
				Code = "SYNTAX_ERROR",
				Locations = { { Line = 1, Column = 1 } },
			},
		}
	end

	local tokens: { Token.Token } = {}
	local errors: { LexerError } = {}

	local len = #source
	local pos = 1
	local line = 1
	local lineStart = 1

	-- Strip UTF-8 BOM if present
	if len >= 3 and string.byte(source, 1) == 0xEF and string.byte(source, 2) == 0xBB and string.byte(source, 3) == 0xBF then
		pos = 4
		lineStart = 4
	end

	local function currentColumn(atPos: number?): number
		local p = atPos or pos
		return (p - lineStart) + 1
	end

	local function pushError(message: string, errLine: number, errCol: number)
		table.insert(errors, {
			Message = message,
			Code = "SYNTAX_ERROR",
			Locations = { { Line = errLine, Column = errCol } },
		})
	end

	table.insert(tokens, Token.new(K.SOF, "<SOF>", 1, 1, 0, 0))

	while pos <= len do
		local b = string.byte(source, pos)

		-- Ignored whitespace & commas: space (32), tab (9), comma (44)
		if b == 32 or b == 9 or b == 44 then
			pos += 1
		-- Newlines: CR (13), LF (10)
		elseif b == 13 then
			pos += 1
			if pos <= len and string.byte(source, pos) == 10 then
				pos += 1
			end
			line += 1
			lineStart = pos
		elseif b == 10 then
			pos += 1
			line += 1
			lineStart = pos
		-- Comments: #
		elseif b == 35 then
			pos += 1
			while pos <= len do
				local cb = string.byte(source, pos)
				if cb == 10 or cb == 13 then
					break
				end
				pos += 1
			end
		-- Punctuators
		elseif b == 33 then -- !
			table.insert(tokens, Token.new(K.BANG, "!", line, currentColumn(), pos, pos))
			pos += 1
		elseif b == 36 then -- $
			table.insert(tokens, Token.new(K.DOLLAR, "$", line, currentColumn(), pos, pos))
			pos += 1
		elseif b == 38 then -- &
			table.insert(tokens, Token.new(K.AMP, "&", line, currentColumn(), pos, pos))
			pos += 1
		elseif b == 40 then -- (
			table.insert(tokens, Token.new(K.PAREN_L, "(", line, currentColumn(), pos, pos))
			pos += 1
		elseif b == 41 then -- )
			table.insert(tokens, Token.new(K.PAREN_R, ")", line, currentColumn(), pos, pos))
			pos += 1
		elseif b == 46 then -- ...
			local startCol = currentColumn()
			if string.byte(source, pos + 1) == 46 and string.byte(source, pos + 2) == 46 then
				table.insert(tokens, Token.new(K.SPREAD, "...", line, startCol, pos, pos + 2))
				pos += 3
			else
				pushError(string.format("Unexpected character '.' at line %d, column %d.", line, startCol), line, startCol)
				pos += 1
			end
		elseif b == 58 then -- :
			table.insert(tokens, Token.new(K.COLON, ":", line, currentColumn(), pos, pos))
			pos += 1
		elseif b == 61 then -- =
			table.insert(tokens, Token.new(K.EQUALS, "=", line, currentColumn(), pos, pos))
			pos += 1
		elseif b == 64 then -- @
			table.insert(tokens, Token.new(K.AT, "@", line, currentColumn(), pos, pos))
			pos += 1
		elseif b == 91 then -- [
			table.insert(tokens, Token.new(K.BRACKET_L, "[", line, currentColumn(), pos, pos))
			pos += 1
		elseif b == 93 then -- ]
			table.insert(tokens, Token.new(K.BRACKET_R, "]", line, currentColumn(), pos, pos))
			pos += 1
		elseif b == 123 then -- {
			table.insert(tokens, Token.new(K.BRACE_L, "{", line, currentColumn(), pos, pos))
			pos += 1
		elseif b == 124 then -- |
			table.insert(tokens, Token.new(K.PIPE, "|", line, currentColumn(), pos, pos))
			pos += 1
		elseif b == 125 then -- }
			table.insert(tokens, Token.new(K.BRACE_R, "}", line, currentColumn(), pos, pos))
			pos += 1
		-- Strings & Block Strings
		elseif b == 34 then -- "
			local startPos = pos
			local startLine = line
			local startCol = currentColumn()

			if string.byte(source, pos + 1) == 34 and string.byte(source, pos + 2) == 34 then
				-- Block string """..."""
				pos += 3
				local chunks: { string } = {}
				local closed = false
				local chunkStart = pos

				while pos <= len do
					local cb = string.byte(source, pos)
					if cb == 92 and string.byte(source, pos + 1) == 34 and string.byte(source, pos + 2) == 34 and string.byte(source, pos + 3) == 34 then
						table.insert(chunks, string.sub(source, chunkStart, pos - 1))
						table.insert(chunks, "\"\"\"")
						pos += 4
						chunkStart = pos
					elseif cb == 34 and string.byte(source, pos + 1) == 34 and string.byte(source, pos + 2) == 34 then
						table.insert(chunks, string.sub(source, chunkStart, pos - 1))
						pos += 3
						closed = true
						break
					elseif cb == 13 then
						pos += 1
						if pos <= len and string.byte(source, pos) == 10 then
							pos += 1
						end
						line += 1
						lineStart = pos
					elseif cb == 10 then
						pos += 1
						line += 1
						lineStart = pos
					else
						pos += 1
					end
				end

				if not closed then
					pushError(string.format("Unterminated block string starting at line %d, column %d.", startLine, startCol), startLine, startCol)
				else
					local value = dedentBlockString(table.concat(chunks))
					table.insert(tokens, Token.new(K.BLOCK_STRING, value, startLine, startCol, startPos, pos - 1))
				end
			else
				-- Regular string "..."
				pos += 1
				local chars: { string } = {}
				local closed = false
				local hadError = false

				while pos <= len do
					local cb = string.byte(source, pos)
					if cb == 34 then
						pos += 1
						closed = true
						break
					elseif cb == 10 or cb == 13 then
						pushError(string.format("Unterminated string literal at line %d, column %d.", startLine, startCol), startLine, startCol)
						hadError = true
						break
					elseif cb == 92 then -- backslash
						pos += 1
						local esc = string.byte(source, pos)
						if esc == nil then
							pushError(string.format("Unterminated escape sequence at line %d, column %d.", line, currentColumn()), line, currentColumn())
							hadError = true
							break
						elseif esc == 34 then
							table.insert(chars, "\"")
							pos += 1
						elseif esc == 92 then
							table.insert(chars, "\\")
							pos += 1
						elseif esc == 47 then
							table.insert(chars, "/")
							pos += 1
						elseif esc == 98 then -- b
							table.insert(chars, "\b")
							pos += 1
						elseif esc == 102 then -- f
							table.insert(chars, "\f")
							pos += 1
						elseif esc == 110 then -- n
							table.insert(chars, "\n")
							pos += 1
						elseif esc == 114 then -- r
							table.insert(chars, "\r")
							pos += 1
						elseif esc == 116 then -- t
							table.insert(chars, "\t")
							pos += 1
						elseif esc == 117 then -- uXXXX
							local h1 = string.byte(source, pos + 1)
							local h2 = string.byte(source, pos + 2)
							local h3 = string.byte(source, pos + 3)
							local h4 = string.byte(source, pos + 4)
							if isHexDigit(h1) and isHexDigit(h2) and isHexDigit(h3) and isHexDigit(h4) then
								local hex = string.sub(source, pos + 1, pos + 4)
								local codepoint = tonumber(hex, 16) or 32
								table.insert(chars, utf8.char(codepoint))
								pos += 5
							else
								pushError(string.format("Invalid unicode escape sequence at line %d, column %d.", line, currentColumn()), line, currentColumn())
								hadError = true
								break
							end
						else
							pushError(string.format("Invalid character escape sequence '\\%s' at line %d, column %d.", string.char(esc), line, currentColumn()), line, currentColumn())
							hadError = true
							break
						end
					else
						table.insert(chars, string.sub(source, pos, pos))
						pos += 1
					end
				end

				if not closed and not hadError then
					pushError(string.format("Unterminated string literal starting at line %d, column %d.", startLine, startCol), startLine, startCol)
				elseif closed then
					table.insert(tokens, Token.new(K.STRING, table.concat(chars), startLine, startCol, startPos, pos - 1))
				end
			end
		-- Numbers: - or digit
		elseif b == 45 or isDigit(b) then
			local startPos = pos
			local startCol = currentColumn()
			local isFloat = false
			local numValid = true

			if b == 45 then
				pos += 1
			end

			local firstDigit = string.byte(source, pos)
			if firstDigit == 48 then -- 0
				pos += 1
				local nextB = string.byte(source, pos)
				if isDigit(nextB) then
					pushError(string.format("Invalid number with leading zero at line %d, column %d.", line, startCol), line, startCol)
					numValid = false
					while isDigit(string.byte(source, pos)) do
						pos += 1
					end
				end
			elseif isDigit(firstDigit) then
				while isDigit(string.byte(source, pos)) do
					pos += 1
				end
			else
				pushError(string.format("Invalid number literal at line %d, column %d.", line, startCol), line, startCol)
				numValid = false
			end

			-- Fractional part
			if string.byte(source, pos) == 46 then
				isFloat = true
				pos += 1
				if not isDigit(string.byte(source, pos)) then
					pushError(string.format("Invalid float literal (expected digit after '.') at line %d, column %d.", line, currentColumn()), line, currentColumn())
					numValid = false
				else
					while isDigit(string.byte(source, pos)) do
						pos += 1
					end
				end
			end

			-- Exponent part
			local expB = string.byte(source, pos)
			if expB == 69 or expB == 101 then
				isFloat = true
				pos += 1
				local signB = string.byte(source, pos)
				if signB == 43 or signB == 45 then
					pos += 1
				end
				if not isDigit(string.byte(source, pos)) then
					pushError(string.format("Invalid float exponent at line %d, column %d.", line, currentColumn()), line, currentColumn())
					numValid = false
				else
					while isDigit(string.byte(source, pos)) do
						pos += 1
					end
				end
			end

			-- Number cannot immediately precede a NameStart
			if isNameStart(string.byte(source, pos)) then
				pushError(string.format("Invalid character immediately following number at line %d, column %d.", line, currentColumn()), line, currentColumn())
				numValid = false
			end

			if numValid then
				local raw = string.sub(source, startPos, pos - 1)
				table.insert(tokens, Token.new(if isFloat then K.FLOAT else K.INT, raw, line, startCol, startPos, pos - 1))
			end
		-- Names
		elseif isNameStart(b) then
			local startPos = pos
			local startCol = currentColumn()
			pos += 1
			while isNameContinue(string.byte(source, pos)) do
				pos += 1
			end
			local raw = string.sub(source, startPos, pos - 1)
			table.insert(tokens, Token.new(K.NAME, raw, line, startCol, startPos, pos - 1))
		else
			local startCol = currentColumn()
			pushError(string.format("Unexpected character %q at line %d, column %d.", string.sub(source, pos, pos), line, startCol), line, startCol)
			pos += 1
		end
	end

	table.insert(tokens, Token.new(K.EOF, "<EOF>", line, currentColumn(), pos, pos))
	return tokens, errors
end

return Lexer
