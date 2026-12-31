--!strict
--[[
	BloxQL.Config
	Default runtime configuration and limit safeguards.
]]

export type BloxQLConfig = {
	MaxDepth: number,
	MaxComplexity: number,
	MaxFields: number,
	MaxAliases: number,
	MaxQueryLength: number,
	MaxVariables: number,
	ExecutionTimeoutSeconds: number,
	EnableIntrospection: boolean,
	EnableQueryCache: boolean,
	DefaultCacheTTL: number,
	ExposeInternalErrors: boolean,
	AllowPartialData: boolean,
	StrictValidation: boolean,
	DefaultComplexityPerField: number,
	ListComplexityMultiplier: number,
	ParallelFieldResolution: boolean,
}

local Config = {}

Config.Defaults = {
	MaxDepth = 10,
	MaxComplexity = 250,
	MaxFields = 100,
	MaxAliases = 25,
	MaxQueryLength = 16384,
	MaxVariables = 50,
	ExecutionTimeoutSeconds = 5,
	EnableIntrospection = true,
	EnableQueryCache = false,
	DefaultCacheTTL = 5,
	ExposeInternalErrors = false,
	AllowPartialData = true,
	StrictValidation = true,
	DefaultComplexityPerField = 1,
	ListComplexityMultiplier = 5,
	ParallelFieldResolution = true,
} :: BloxQLConfig

function Config.Merge(overrides: { [string]: any }?): BloxQLConfig
	local merged: { [string]: any } = {}
	for k, v in pairs(Config.Defaults :: { [string]: any }) do
		merged[k] = v
	end
	if type(overrides) == "table" then
		for k, v in pairs(overrides) do
			if (Config.Defaults :: { [string]: any })[k] ~= nil then
				merged[k] = v
			end
		end
	end
	return merged :: BloxQLConfig
end

return Config
