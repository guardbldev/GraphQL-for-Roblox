--!strict
--[[
	BloxQL.Parser.AST
	Abstract Syntax Tree node constructors and query pretty-printer.
]]

export type Location = {
	Line: number,
	Column: number,
	Start: number?,
	End: number?,
}

export type ASTNode = {
	Kind: string,
	Location: Location?,
	[string]: any,
}

local AST = {}

AST.Kinds = {
	Document = "Document",
	OperationDefinition = "OperationDefinition",
	VariableDefinition = "VariableDefinition",
	Variable = "Variable",
	SelectionSet = "SelectionSet",
	Field = "Field",
	Argument = "Argument",
	FragmentSpread = "FragmentSpread",
	InlineFragment = "InlineFragment",
	FragmentDefinition = "FragmentDefinition",
	Directive = "Directive",
	IntValue = "IntValue",
	FloatValue = "FloatValue",
	StringValue = "StringValue",
	BooleanValue = "BooleanValue",
	NullValue = "NullValue",
	EnumValue = "EnumValue",
	ListValue = "ListValue",
	ObjectValue = "ObjectValue",
	ObjectField = "ObjectField",
	NamedType = "NamedType",
	ListType = "ListType",
	NonNullType = "NonNullType",
	Name = "Name",
}

local function locFromToken(token: any?): Location?
	if not token then
		return nil
	end
	return {
		Line = token.Line,
		Column = token.Column,
		Start = token.Start,
		End = token.End,
	}
end

function AST.Name(value: string, token: any?): ASTNode
	return {
		Kind = AST.Kinds.Name,
		Value = value,
		Location = locFromToken(token),
	}
end

function AST.Document(definitions: { ASTNode }, token: any?): ASTNode
	return {
		Kind = AST.Kinds.Document,
		Definitions = definitions,
		Location = locFromToken(token),
	}
end

function AST.OperationDefinition(operation: string, name: ASTNode?, variableDefinitions: { ASTNode }, directives: { ASTNode }, selectionSet: ASTNode, token: any?): ASTNode
	return {
		Kind = AST.Kinds.OperationDefinition,
		Operation = operation,
		Name = name,
		VariableDefinitions = variableDefinitions,
		Directives = directives,
		SelectionSet = selectionSet,
		Location = locFromToken(token),
	}
end

function AST.VariableDefinition(variable: ASTNode, typeNode: ASTNode, defaultValue: ASTNode?, token: any?): ASTNode
	return {
		Kind = AST.Kinds.VariableDefinition,
		Variable = variable,
		Type = typeNode,
		DefaultValue = defaultValue,
		Location = locFromToken(token),
	}
end

function AST.Variable(name: ASTNode, token: any?): ASTNode
	return {
		Kind = AST.Kinds.Variable,
		Name = name,
		Location = locFromToken(token),
	}
end

function AST.SelectionSet(selections: { ASTNode }, token: any?): ASTNode
	return {
		Kind = AST.Kinds.SelectionSet,
		Selections = selections,
		Location = locFromToken(token),
	}
end

function AST.Field(alias: ASTNode?, name: ASTNode, arguments: { ASTNode }, directives: { ASTNode }, selectionSet: ASTNode?, token: any?): ASTNode
	return {
		Kind = AST.Kinds.Field,
		Alias = alias,
		Name = name,
		Arguments = arguments,
		Directives = directives,
		SelectionSet = selectionSet,
		Location = locFromToken(token),
	}
end

function AST.Argument(name: ASTNode, value: ASTNode, token: any?): ASTNode
	return {
		Kind = AST.Kinds.Argument,
		Name = name,
		Value = value,
		Location = locFromToken(token),
	}
end

function AST.FragmentSpread(name: ASTNode, directives: { ASTNode }, token: any?): ASTNode
	return {
		Kind = AST.Kinds.FragmentSpread,
		Name = name,
		Directives = directives,
		Location = locFromToken(token),
	}
end

function AST.InlineFragment(typeCondition: ASTNode?, directives: { ASTNode }, selectionSet: ASTNode, token: any?): ASTNode
	return {
		Kind = AST.Kinds.InlineFragment,
		TypeCondition = typeCondition,
		Directives = directives,
		SelectionSet = selectionSet,
		Location = locFromToken(token),
	}
end

function AST.FragmentDefinition(name: ASTNode, typeCondition: ASTNode, directives: { ASTNode }, selectionSet: ASTNode, token: any?): ASTNode
	return {
		Kind = AST.Kinds.FragmentDefinition,
		Name = name,
		TypeCondition = typeCondition,
		Directives = directives,
		SelectionSet = selectionSet,
		Location = locFromToken(token),
	}
end

function AST.Directive(name: ASTNode, arguments: { ASTNode }, token: any?): ASTNode
	return {
		Kind = AST.Kinds.Directive,
		Name = name,
		Arguments = arguments,
		Location = locFromToken(token),
	}
end

function AST.IntValue(value: string, token: any?): ASTNode
	return {
		Kind = AST.Kinds.IntValue,
		Value = value,
		Location = locFromToken(token),
	}
end

function AST.FloatValue(value: string, token: any?): ASTNode
	return {
		Kind = AST.Kinds.FloatValue,
		Value = value,
		Location = locFromToken(token),
	}
end

function AST.StringValue(value: string, block: boolean?, token: any?): ASTNode
	return {
		Kind = AST.Kinds.StringValue,
		Value = value,
		Block = block == true,
		Location = locFromToken(token),
	}
end

function AST.BooleanValue(value: boolean, token: any?): ASTNode
	return {
		Kind = AST.Kinds.BooleanValue,
		Value = value,
		Location = locFromToken(token),
	}
end

function AST.NullValue(token: any?): ASTNode
	return {
		Kind = AST.Kinds.NullValue,
		Location = locFromToken(token),
	}
end

function AST.EnumValue(value: string, token: any?): ASTNode
	return {
		Kind = AST.Kinds.EnumValue,
		Value = value,
		Location = locFromToken(token),
	}
end

function AST.ListValue(values: { ASTNode }, token: any?): ASTNode
	return {
		Kind = AST.Kinds.ListValue,
		Values = values,
		Location = locFromToken(token),
	}
end

function AST.ObjectValue(fields: { ASTNode }, token: any?): ASTNode
	return {
		Kind = AST.Kinds.ObjectValue,
		Fields = fields,
		Location = locFromToken(token),
	}
end

function AST.ObjectField(name: ASTNode, value: ASTNode, token: any?): ASTNode
	return {
		Kind = AST.Kinds.ObjectField,
		Name = name,
		Value = value,
		Location = locFromToken(token),
	}
end

function AST.NamedType(name: ASTNode, token: any?): ASTNode
	return {
		Kind = AST.Kinds.NamedType,
		Name = name,
		Location = locFromToken(token),
	}
end

function AST.ListType(innerType: ASTNode, token: any?): ASTNode
	return {
		Kind = AST.Kinds.ListType,
		Type = innerType,
		Location = locFromToken(token),
	}
end

function AST.NonNullType(innerType: ASTNode, token: any?): ASTNode
	return {
		Kind = AST.Kinds.NonNullType,
		Type = innerType,
		Location = locFromToken(token),
	}
end

local function escapeString(str: string): string
	local out = string.gsub(str, "\\", "\\\\")
	out = string.gsub(out, "\"", "\\\"")
	out = string.gsub(out, "\n", "\\n")
	out = string.gsub(out, "\r", "\\r")
	out = string.gsub(out, "\t", "\\t")
	return "\"" .. out .. "\""
end

local function printType(typeNode: ASTNode): string
	if typeNode.Kind == AST.Kinds.NamedType then
		return typeNode.Name.Value
	elseif typeNode.Kind == AST.Kinds.ListType then
		return "[" .. printType(typeNode.Type) .. "]"
	elseif typeNode.Kind == AST.Kinds.NonNullType then
		return printType(typeNode.Type) .. "!"
	end
	return ""
end

local function printValue(valNode: ASTNode): string
	local k = valNode.Kind
	if k == AST.Kinds.Variable then
		return "$" .. valNode.Name.Value
	elseif k == AST.Kinds.IntValue or k == AST.Kinds.FloatValue or k == AST.Kinds.EnumValue then
		return tostring(valNode.Value)
	elseif k == AST.Kinds.BooleanValue then
		return if valNode.Value then "true" else "false"
	elseif k == AST.Kinds.NullValue then
		return "null"
	elseif k == AST.Kinds.StringValue then
		return escapeString(valNode.Value)
	elseif k == AST.Kinds.ListValue then
		local parts: { string } = {}
		for _, item in ipairs(valNode.Values) do
			table.insert(parts, printValue(item))
		end
		return "[" .. table.concat(parts, ", ") .. "]"
	elseif k == AST.Kinds.ObjectValue then
		local parts: { string } = {}
		for _, f in ipairs(valNode.Fields) do
			table.insert(parts, f.Name.Value .. ": " .. printValue(f.Value))
		end
		return "{ " .. table.concat(parts, ", ") .. " }"
	end
	return ""
end

local function printSelectionSet(selSet: ASTNode, indent: string): string
	local lines: { string } = { "{" }
	local childIndent = indent .. "    "
	for _, sel in ipairs(selSet.Selections) do
		if sel.Kind == AST.Kinds.Field then
			local header = childIndent
			if sel.Alias then
				header ..= sel.Alias.Value .. ": "
			end
			header ..= sel.Name.Value
			if sel.Arguments and #sel.Arguments > 0 then
				local args: { string } = {}
				for _, arg in ipairs(sel.Arguments) do
					table.insert(args, arg.Name.Value .. ": " .. printValue(arg.Value))
				end
				header ..= "(" .. table.concat(args, ", ") .. ")"
			end
			if sel.SelectionSet then
				header ..= " " .. printSelectionSet(sel.SelectionSet, childIndent)
			end
			table.insert(lines, header)
		elseif sel.Kind == AST.Kinds.FragmentSpread then
			table.insert(lines, childIndent .. "..." .. sel.Name.Value)
		elseif sel.Kind == AST.Kinds.InlineFragment then
			local cond = if sel.TypeCondition then " on " .. sel.TypeCondition.Name.Value else ""
			table.insert(lines, childIndent .. "..." .. cond .. " " .. printSelectionSet(sel.SelectionSet, childIndent))
		end
	end
	table.insert(lines, indent .. "}")
	return table.concat(lines, "\n")
end

function AST.Print(doc: ASTNode): string
	if not doc or doc.Kind ~= AST.Kinds.Document then
		return ""
	end
	local out: { string } = {}
	for _, def in ipairs(doc.Definitions) do
		if def.Kind == AST.Kinds.OperationDefinition then
			local parts: { string } = {}
			local hasHeader = def.Name ~= nil or #def.VariableDefinitions > 0 or def.Operation ~= "query"
			if hasHeader then
				table.insert(parts, def.Operation)
				if def.Name then
					table.insert(parts, " " .. def.Name.Value)
				end
				if #def.VariableDefinitions > 0 then
					local vdefs: { string } = {}
					for _, vd in ipairs(def.VariableDefinitions) do
						local s = "$" .. vd.Variable.Name.Value .. ": " .. printType(vd.Type)
						if vd.DefaultValue then
							s ..= " = " .. printValue(vd.DefaultValue)
						end
						table.insert(vdefs, s)
					end
					table.insert(parts, "(" .. table.concat(vdefs, ", ") .. ")")
				end
				table.insert(parts, " ")
			end
			table.insert(parts, printSelectionSet(def.SelectionSet, ""))
			table.insert(out, table.concat(parts))
		elseif def.Kind == AST.Kinds.FragmentDefinition then
			local line = string.format("fragment %s on %s %s", def.Name.Value, def.TypeCondition.Name.Value, printSelectionSet(def.SelectionSet, ""))
			table.insert(out, line)
		end
	end
	return table.concat(out, "\n\n")
end

return AST
