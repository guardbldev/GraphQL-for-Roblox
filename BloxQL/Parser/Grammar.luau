--!strict
--[[
	BloxQL.Parser.Grammar
	Formal grammar specification and feature matrix for the BloxQL query language.
]]

local Grammar = {}

Grammar.EBNF = [[
Document              ::= Definition+
Definition            ::= OperationDefinition | FragmentDefinition

OperationDefinition   ::= SelectionSet
                        | OperationType Name? VariableDefinitions? Directives? SelectionSet
OperationType         ::= 'query' | 'mutation'

VariableDefinitions   ::= '(' VariableDefinition+ ')'
VariableDefinition    ::= Variable ':' Type DefaultValue?
Variable              ::= '$' Name
DefaultValue          ::= '=' Value

SelectionSet          ::= '{' Selection+ '}'
Selection             ::= Field | FragmentSpread | InlineFragment

Field                 ::= Alias? Name Arguments? Directives? SelectionSet?
Alias                 ::= Name ':'

Arguments             ::= '(' Argument+ ')'
Argument              ::= Name ':' Value

FragmentSpread        ::= '...' FragmentName Directives?
InlineFragment        ::= '...' TypeCondition? Directives? SelectionSet
FragmentDefinition    ::= 'fragment' FragmentName TypeCondition Directives? SelectionSet
FragmentName          ::= Name (except 'on')
TypeCondition         ::= 'on' NamedType

Directives            ::= Directive+
Directive             ::= '@' Name Arguments?

Value                 ::= Variable
                        | IntValue
                        | FloatValue
                        | StringValue
                        | BooleanValue
                        | NullValue
                        | EnumValue
                        | ListValue
                        | ObjectValue

ListValue             ::= '[' Value* ']'
ObjectValue           ::= '{' ObjectField* '}'
ObjectField           ::= Name ':' Value

Type                  ::= NamedType | ListType | NonNullType
NamedType             ::= Name
ListType              ::= '[' Type ']'
NonNullType           ::= NamedType '!' | ListType '!'

Name                  ::= /[_A-Za-z][_0-9A-Za-z]*/
]]

Grammar.SupportedFeatures = {
	"Shorthand anonymous queries ({ ... })",
	"Named and typed query & mutation operations",
	"Variables with types, non-null markers, and default values",
	"Field aliases and nested selection sets",
	"Arguments (Int, Float, String, BlockString, Boolean, Null, Enum, List, InputObject, Variable)",
	"Named fragments and inline fragments",
	"Comments (# ...) and insignificant commas",
	"Directives syntax (@skip, @include supported at execution)",
	"Schema introspection (__schema, __type)",
}

Grammar.UnsupportedFeatures = {
	"Subscriptions (live streaming over GraphQL transport)",
	"Interfaces and Union abstract types (beyond concrete Object types)",
	"Schema Definition Language (SDL) text parser (schemas are defined via Luau tables)",
	"Custom server-side directive execution hooks",
}

return Grammar
