--!strict
--[[
	BloxQL.Transport.HTTPAdapter
	Optional HTTP transport adapter with request validation, authentication,
	token-bucket rate limiting, payload size limits, and safe GraphQL JSON serialization.
]]

local HttpService = game:GetService("HttpService")

local BloxQLRoot = script.Parent.Parent
local Context = require(BloxQLRoot:WaitForChild("Core"):WaitForChild("Context"))
local ErrorHandler = require(BloxQLRoot:WaitForChild("Execution"):WaitForChild("ErrorHandler"))

export type HTTPRequest = {
	Method: string?,
	Headers: { [string]: string }?,
	Body: string?,
	QueryParams: { [string]: string }?,
	ClientId: string?,
}

export type HTTPResponse = {
	StatusCode: number,
	Headers: { [string]: string },
	Body: string,
}

export type HTTPAdapterOptions = {
	MaxBodyBytes: number?,
	RateLimitCapacity: number?,
	RateLimitRefillPerSec: number?,
	RequireAuth: boolean?,
	Authenticate: ((request: HTTPRequest) -> (boolean, { [string]: any }?, { string }?, string?))?,
	Services: { [string]: any }?,
	AllowIntrospection: boolean?,
}

local HTTPAdapter = {}
HTTPAdapter.__index = HTTPAdapter

local function makeJsonResponse(statusCode: number, payload: { [string]: any }): HTTPResponse
	local ok, encoded = pcall(HttpService.JSONEncode, HttpService, payload)
	if not ok then
		return {
			StatusCode = 500,
			Headers = { ["Content-Type"] = "application/json" },
			Body = '{"data":null,"errors":[{"message":"Failed to serialize response.","extensions":{"code":"INTERNAL_ERROR"}}]}',
		}
	end
	return {
		StatusCode = statusCode,
		Headers = { ["Content-Type"] = "application/json" },
		Body = encoded,
	}
end

local function makeErrorPayload(message: string, code: string): { [string]: any }
	return {
		data = nil,
		errors = {
			{
				message = message,
				extensions = { code = code },
			},
		},
	}
end

function HTTPAdapter.new(engine: any, options: HTTPAdapterOptions?)
	assert(engine ~= nil, "HTTPAdapter requires a BloxQL engine instance")
	local opts = options or {}

	local self = setmetatable({
		_engine = engine,
		_maxBodyBytes = opts.MaxBodyBytes or 32768,
		_capacity = opts.RateLimitCapacity or 30,
		_refillPerSec = opts.RateLimitRefillPerSec or 5,
		_requireAuth = opts.RequireAuth == true,
		_authenticate = opts.Authenticate,
		_services = opts.Services or {},
		_buckets = {} :: { [string]: { Tokens: number, LastTick: number } },
	}, HTTPAdapter)

	return self
end

function HTTPAdapter:_consumeToken(clientId: string): boolean
	local now = os.clock()
	local bucket = self._buckets[clientId]
	if not bucket then
		bucket = {
			Tokens = self._capacity,
			LastTick = now,
		}
		self._buckets[clientId] = bucket
	end

	local elapsed = math.max(0, now - bucket.LastTick)
	bucket.Tokens = math.min(self._capacity, bucket.Tokens + elapsed * self._refillPerSec)
	bucket.LastTick = now

	if bucket.Tokens >= 1 then
		bucket.Tokens -= 1
		return true
	end
	return false
end

function HTTPAdapter:HandleRequest(request: HTTPRequest): HTTPResponse
	if type(request) ~= "table" then
		return makeJsonResponse(400, makeErrorPayload("Invalid HTTP request object.", "BAD_REQUEST"))
	end

	local clientId = if type(request.ClientId) == "string" and request.ClientId ~= "" then request.ClientId else "anonymous"
	if not self:_consumeToken(clientId) then
		return makeJsonResponse(429, makeErrorPayload("Rate limit exceeded. Try again shortly.", "RATE_LIMITED"))
	end

	local method = string.upper(request.Method or "POST")
	if method ~= "POST" and method ~= "GET" then
		return makeJsonResponse(405, makeErrorPayload("Only GET and POST requests are supported.", "METHOD_NOT_ALLOWED"))
	end

	-- Authentication (server-side only, never trust request body permissions)
	local authData: { [string]: any } = {}
	local grantedPermissions: { string } = {}
	if type(self._authenticate) == "function" then
		local okCall, isAuthed, authInfo, perms, authErr = pcall(self._authenticate, request)
		if not okCall then
			return makeJsonResponse(500, makeErrorPayload("Authentication handler error.", "INTERNAL_ERROR"))
		end
		if not isAuthed then
			return makeJsonResponse(401, makeErrorPayload(authErr or "Unauthorized.", "UNAUTHORIZED"))
		end
		if type(authInfo) == "table" then
			authData = authInfo
		end
		if type(perms) == "table" then
			grantedPermissions = perms
		end
	elseif self._requireAuth then
		return makeJsonResponse(401, makeErrorPayload("Authentication is required.", "UNAUTHORIZED"))
	end

	local query: string? = nil
	local variables: { [string]: any }? = nil
	local operationName: string? = nil

	if method == "POST" then
		local body = request.Body or ""
		if #body > self._maxBodyBytes then
			return makeJsonResponse(413, makeErrorPayload(string.format("Request body exceeds limit of %d bytes.", self._maxBodyBytes), "PAYLOAD_TOO_LARGE"))
		end
		if body == "" then
			return makeJsonResponse(400, makeErrorPayload("Request body cannot be empty.", "BAD_REQUEST"))
		end
		local okJson, decoded = pcall(HttpService.JSONDecode, HttpService, body)
		if not okJson or type(decoded) ~= "table" then
			return makeJsonResponse(400, makeErrorPayload("Malformed JSON request body.", "BAD_REQUEST"))
		end
		if type(decoded.query) ~= "string" then
			return makeJsonResponse(400, makeErrorPayload("Request JSON must include a string 'query' field.", "BAD_REQUEST"))
		end
		query = decoded.query
		if decoded.variables ~= nil then
			if type(decoded.variables) ~= "table" then
				return makeJsonResponse(400, makeErrorPayload("'variables' must be a JSON object.", "BAD_REQUEST"))
			end
			variables = decoded.variables
		end
		if type(decoded.operationName) == "string" then
			operationName = decoded.operationName
		end
	else
		local qp = request.QueryParams or {}
		if type(qp.query) ~= "string" or qp.query == "" then
			return makeJsonResponse(400, makeErrorPayload("GET request requires 'query' parameter.", "BAD_REQUEST"))
		end
		query = qp.query
		if type(qp.variables) == "string" and qp.variables ~= "" then
			local okVars, decodedVars = pcall(HttpService.JSONDecode, HttpService, qp.variables)
			if not okVars or type(decodedVars) ~= "table" then
				return makeJsonResponse(400, makeErrorPayload("'variables' query parameter must be valid JSON.", "BAD_REQUEST"))
			end
			variables = decodedVars
		end
		if type(qp.operationName) == "string" then
			operationName = qp.operationName
		end
	end

	local ctx = Context.FromTrustedServer({
		Auth = authData,
		Permissions = grantedPermissions,
		Services = self._services,
	}, {
		Transport = "HTTP",
		ClientId = clientId,
	})

	local res = self._engine:Execute(query, variables, ctx, {
		OperationName = operationName,
		IsTrustedContext = true,
	})

	local jsonOut: { [string]: any } = {
		data = res.Data,
	}
	if res.Errors and #res.Errors > 0 then
		local errList = {}
		for _, err in ipairs(res.Errors) do
			table.insert(errList, ErrorHandler.ToGraphQLJSONError(err))
		end
		jsonOut.errors = errList
	end
	if res.Extensions then
		jsonOut.extensions = {
			executionTimeMs = res.Extensions.ExecutionTimeMs,
			requestId = res.Extensions.RequestId,
		}
	end

	local status = if res.Data == nil and res.Errors and #res.Errors > 0 then 400 else 200
	return makeJsonResponse(status, jsonOut)
end

-- Helper for outbound calls from a Roblox server to a trusted external GraphQL/BloxQL service
function HTTPAdapter.SendToExternalEndpoint(
	url: string,
	query: string,
	variables: { [string]: any }?,
	headers: { [string]: string }?
): (boolean, { [string]: any }?, string?)
	assert(type(url) == "string" and url ~= "", "Endpoint URL is required")
	assert(type(query) == "string" and query ~= "", "Query string is required")

	local reqHeaders: { [string]: string } = {
		["Content-Type"] = "application/json",
	}
	if type(headers) == "table" then
		for k, v in pairs(headers) do
			reqHeaders[k] = v
		end
	end

	local okEnc, body = pcall(HttpService.JSONEncode, HttpService, {
		query = query,
		variables = variables,
	})
	if not okEnc then
		return false, nil, "Failed to encode GraphQL request payload."
	end

	local okReq, resp = pcall(HttpService.RequestAsync, HttpService, {
		Url = url,
		Method = "POST",
		Headers = reqHeaders,
		Body = body,
	})
	if not okReq then
		return false, nil, "HTTP request failed: " .. tostring(resp)
	end
	if not resp.Success then
		return false, nil, string.format("HTTP %d: %s", resp.StatusCode, resp.StatusMessage)
	end

	local okDec, decoded = pcall(HttpService.JSONDecode, HttpService, resp.Body)
	if not okDec then
		return false, nil, "Failed to decode JSON response from endpoint."
	end
	return true, decoded, nil
end

return HTTPAdapter
