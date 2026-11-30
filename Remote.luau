-- Remote control client: syncs Denzero with the DenzeroRemote relay (RemoteServer/), which
-- serves the browser dashboard. Protocol: RemoteServer/README.md.
--
-- Every request is signed with HMAC-SHA256 over a timestamp, a one-time nonce, the method,
-- the path and the body, so the API key itself never leaves this machine's files. Every
-- response is signed too, and commands are only acted on after that signature checks out.
-- Gameplay logic stays in MainLogic: this module only calls GetRemoteSnapshot and
-- HandleRemoteCommand on it.
local HttpService = game:GetService("HttpService")

local Remote = {}
Remote.__index = Remote

local CONFIG = {
    DefaultUrl = "http://localhost:8787",
    CredentialsFolder = "Denzero",
    CredentialsFile = "Denzero/remote.json",
    SyncInterval = 1, -- seconds between syncs while connected
    MaxBackoff = 30, -- seconds, after repeated failures
    CommandTtl = 60, -- commands older than this (server clock) are cancelled as stale
    MaxHandledIds = 500,
    MaxOutbox = 200,
    MaxResultsPerSync = 50,
    MaxCommandsPerSync = 20,
    MinKeyLength = 32,
}

-- RFC 4231 test case 2 as base64; checked against the executor's crypt.hmac at startup
local HMAC_TEST = {
    Key = "Jefe",
    Data = "what do ya want for nothing?",
    Expected = "W9zBRr9gdU5qBCQmCJV1x1oAPwidJzmDnexYuWTsOEM=",
}

local Executor = {}
do
    local env = getfenv(0)
    Executor.Request = env.request or env.http_request
    Executor.Crypt = env.crypt
    Executor.ReadFile = env.readfile
    Executor.WriteFile = env.writefile
    Executor.IsFile = env.isfile
    Executor.IsFolder = env.isfolder
    Executor.MakeFolder = env.makefolder
end

-- Potassium's crypt.hmac(key, data, "sha256") returns base64 (verified against RFC 4231)
local function Hmac(key: string, message: string): string?
    local crypt = Executor.Crypt
    if type(crypt) ~= "table" or type(crypt.hmac) ~= "function" then
        return nil
    end

    local ok, digest = pcall(crypt.hmac, key, message, "sha256")
    if ok and type(digest) == "string" then
        return digest
    end

    return nil
end

local function HmacWorks(): boolean
    return Hmac(HMAC_TEST.Key, HMAC_TEST.Data) == HMAC_TEST.Expected
end

-- http only to this machine; anything remote must be https
local function NormalizeUrl(url: any): string?
    if type(url) ~= "string" then
        return nil
    end

    url = url:match("^%s*(.-)%s*$"):gsub("/+$", "")

    if url:match("^http://localhost:%d+$") or url:match("^http://127%.0%.0%.1:%d+$") then
        return url
    end

    if url:match("^https://[%w%.%-]+:?%d*$") then
        return url
    end

    return nil
end

local function ValidKey(key: any): boolean
    return type(key) == "string" and #key >= CONFIG.MinKeyLength and #key <= 256 and key:match("^[%w%-_=+/]+$") ~= nil
end

local function Header(headers: any, name: string): string?
    if type(headers) ~= "table" then
        return nil
    end

    local wanted = name:lower()
    for key, value in headers do
        if type(key) == "string" and key:lower() == wanted then
            return tostring(value)
        end
    end

    return nil
end

local function Truncate(text: any, limit: number): string?
    if text == nil then
        return nil
    end
    text = tostring(text)
    return #text > limit and (text:sub(1, limit - 3) .. "...") or text
end

function Remote.new(logic: any)
    local self = setmetatable({}, Remote)

    self.logic = logic
    self.url = CONFIG.DefaultUrl
    self.key = nil
    self.enabled = false

    self.status = "Disabled"
    self.lastError = nil
    self.lastSync = nil
    self.failures = 0
    self.clockOffset = 0
    self.sessionId = HttpService:GenerateGUID(false)

    self.handled = {} -- command id -> true
    self.handledOrder = {}
    self.outbox = {} -- results waiting to be delivered to the relay

    self.thread = nil
    self.running = false
    self.wakeRequested = false
    self.cryptoOk = HmacWorks()

    self:LoadCredentials()
    return self
end

------------------------------------------------------------------
-- Credentials: kept in the executor workspace, never in the UI config, logs or status
------------------------------------------------------------------
function Remote:LoadCredentials()
    if not (Executor.IsFile and Executor.ReadFile) then
        return
    end

    local ok, data = pcall(function()
        if not Executor.IsFile(CONFIG.CredentialsFile) then
            return nil
        end
        return HttpService:JSONDecode(Executor.ReadFile(CONFIG.CredentialsFile))
    end)

    if ok and type(data) == "table" then
        self.url = NormalizeUrl(data.url) or CONFIG.DefaultUrl
        self.key = ValidKey(data.key) and data.key or nil
        self.enabled = data.enabled == true
    end
end

function Remote:SaveCredentials(): boolean
    if not Executor.WriteFile then
        return false
    end

    local ok = pcall(function()
        if Executor.IsFolder and Executor.MakeFolder and not Executor.IsFolder(CONFIG.CredentialsFolder) then
            Executor.MakeFolder(CONFIG.CredentialsFolder)
        end
        Executor.WriteFile(CONFIG.CredentialsFile, HttpService:JSONEncode({
            url = self.url,
            key = self.key,
            enabled = self.enabled,
        }))
    end)

    return ok
end

function Remote:HasKey(): boolean
    return self.key ~= nil
end

function Remote:GetUrl(): string
    return self.url
end

-- Returns ok, message. The message never contains the key.
function Remote:SetKey(key: any): (boolean, string)
    if type(key) == "string" then
        key = key:match("^%s*(.-)%s*$")
    end

    if not ValidKey(key) then
        return false, ("That doesn't look like a DenzeroRemote key (%d+ characters, letters, digits, - and _)."):format(CONFIG.MinKeyLength)
    end

    self.key = key
    self.failures = 0
    self.wakeRequested = true
    self.lastError = nil
    self:SaveCredentials()
    return true, "API key saved."
end

function Remote:ForgetKey()
    self.key = nil
    self.enabled = false
    self.status = "Disabled"
    self:SaveCredentials()
end

function Remote:SetUrl(url: any): (boolean, string)
    local normalized = NormalizeUrl(url)
    if not normalized then
        return false, "Use http://localhost:PORT for this PC, or an https:// address."
    end

    self.url = normalized
    self.failures = 0
    self:SaveCredentials()
    return true, "Relay address saved."
end

function Remote:SetEnabled(state: boolean)
    self.enabled = state == true
    self.wakeRequested = true
    self.failures = 0
    self.lastError = nil
    self.status = self.enabled and "Connecting" or "Disabled"
    self:SaveCredentials()
end

------------------------------------------------------------------
-- Transport
------------------------------------------------------------------
function Remote:SignedRequest(method: string, path: string, body: string): (any, string?)
    if not Executor.Request then
        return nil, "this executor has no request function"
    end

    local timestamp = tostring(os.time() + self.clockOffset)
    local nonce = HttpService:GenerateGUID(false)
    local signature = Hmac(self.key, table.concat({ timestamp, nonce, method, path, body }, "\n"))
    if not signature then
        return nil, "HMAC-SHA256 unavailable"
    end

    local ok, response = pcall(Executor.Request, {
        Url = self.url .. path,
        Method = method,
        Headers = {
            ["Content-Type"] = "application/json",
            ["X-Denzero-Time"] = timestamp,
            ["X-Denzero-Nonce"] = nonce,
            ["X-Denzero-Signature"] = signature,
        },
        Body = body,
    })

    if not ok or type(response) ~= "table" then
        return nil, "relay unreachable"
    end

    local status = tonumber(response.StatusCode) or 0
    local text = type(response.Body) == "string" and response.Body or ""

    if status == 401 then
        -- Unsigned error body; only the clock hint is used from it
        local okDecode, info = pcall(HttpService.JSONDecode, HttpService, text)
        if okDecode and type(info) == "table" and info.error == "clock" and type(info.serverTime) == "number" then
            self.clockOffset = math.floor(info.serverTime - os.time())
            return nil, "clock adjusted"
        end
        return nil, "unauthorized"
    end

    if status ~= 200 then
        return nil, "relay answered HTTP " .. tostring(status)
    end

    -- The relay signs every response; anything else is not acted on
    local responseTime = Header(response.Headers, "X-Denzero-Time")
    local responseSignature = Header(response.Headers, "X-Denzero-Signature")
    local expected = responseTime and Hmac(self.key, table.concat({ "response", nonce, responseTime, text }, "\n"))
    if not responseSignature or not expected or expected ~= responseSignature then
        return nil, "response signature invalid"
    end

    local okDecode, data = pcall(HttpService.JSONDecode, HttpService, text)
    if not okDecode or type(data) ~= "table" then
        return nil, "malformed response"
    end

    return data, nil
end

------------------------------------------------------------------
-- Commands
------------------------------------------------------------------
function Remote:Report(id: string, status: string, detail: string?)
    if #self.outbox >= CONFIG.MaxOutbox then
        table.remove(self.outbox, 1)
    end

    table.insert(self.outbox, { id = id, status = status, detail = Truncate(detail, 200) })
end

function Remote:MarkHandled(id: string)
    self.handled[id] = true
    table.insert(self.handledOrder, id)

    while #self.handledOrder > CONFIG.MaxHandledIds do
        self.handled[table.remove(self.handledOrder, 1)] = nil
    end
end

local function ValidCommand(command: any): boolean
    return type(command) == "table"
        and type(command.id) == "string"
        and #command.id >= 8
        and #command.id <= 64
        and command.id:match("^[%w%-]+$") ~= nil
        and type(command.type) == "string"
        and #command.type <= 32
        and command.type:match("^[%a_]+$") ~= nil
        and (command.args == nil or type(command.args) == "table")
        and type(command.createdAt) == "number"
end

function Remote:HandleCommands(commands: any, serverTime: number?)
    if type(commands) ~= "table" then
        return
    end

    for index, command in commands do
        if index > CONFIG.MaxCommandsPerSync then
            break
        end

        if not ValidCommand(command) then
            if type(command) == "table" and type(command.id) == "string" and #command.id <= 64 then
                self:Report(command.id, "rejected", "malformed command")
            end
        elseif not self.handled[command.id] then
            self:MarkHandled(command.id)

            local age = serverTime and (serverTime - command.createdAt) or 0
            if age > CONFIG.CommandTtl then
                self:Report(command.id, "cancelled", ("stale: issued %ds ago"):format(math.floor(age)))
            else
                local id = command.id
                local ok, err = pcall(self.logic.HandleRemoteCommand, self.logic, command.type, command.args or {}, function(status: string, detail: string?)
                    self:Report(id, status, detail)
                end)

                if not ok then
                    self:Report(id, "failed", "error: " .. tostring(err))
                end
            end
        end
    end
end

------------------------------------------------------------------
-- Sync loop
------------------------------------------------------------------
function Remote:Sync(): boolean
    local okSnapshot, snapshot = pcall(self.logic.GetRemoteSnapshot, self.logic)
    if not okSnapshot then
        snapshot = { error = "snapshot failed" }
    end

    local okState, state = pcall(HttpService.JSONEncode, HttpService, snapshot)
    if not okState then
        state = HttpService:JSONEncode({ error = "snapshot not encodable" })
    end

    local sending = {}
    for index = 1, math.min(#self.outbox, CONFIG.MaxResultsPerSync) do
        sending[index] = self.outbox[index]
    end

    local body = HttpService:JSONEncode({
        sessionId = self.sessionId,
        state = state,
        results = sending,
    })

    local data, err = self:SignedRequest("POST", "/api/agent/sync", body)
    if not data then
        self.lastError = err
        return false
    end

    -- Delivered: drop exactly what was sent (newer reports stay queued)
    for _ = 1, #sending do
        table.remove(self.outbox, 1)
    end

    if type(data.serverTime) == "number" then
        self.clockOffset = math.floor(data.serverTime - os.time())
    end

    self:HandleCommands(data.commands, tonumber(data.serverTime))
    self.lastSync = os.clock()
    self.lastError = nil
    return true
end

function Remote:Step(): number
    if not self.enabled then
        self.status = "Disabled"
        return 1
    end

    if not self.cryptoOk then
        self.status = "Unavailable: this executor's HMAC-SHA256 failed its self-test"
        return 5
    end

    if not self.key then
        self.status = "No API key: paste the key DenzeroRemote printed"
        return 1
    end

    if self:Sync() then
        self.failures = 0
        self.status = "Connected"
        return CONFIG.SyncInterval
    end

    if self.lastError == "clock adjusted" then
        return 0.2
    end

    self.failures += 1
    local delay = math.min(CONFIG.SyncInterval * 2 ^ math.min(self.failures, 5), CONFIG.MaxBackoff)

    if self.lastError == "unauthorized" then
        self.status = "Unauthorized: the API key doesn't match the relay's"
        delay = CONFIG.MaxBackoff
    else
        self.status = ("Disconnected (%s), retrying in %ds"):format(tostring(self.lastError), math.floor(delay))
    end

    if self.failures == 1 and self.logic then
        self.logic:Log("Remote: " .. self.status)
    end

    return delay
end

function Remote:Start()
    if self.running then
        return
    end

    self.running = true
    self.thread = task.spawn(function()
        while self.running do
            local ok, delay = pcall(self.Step, self)
            if not ok then
                warn("[Denzero] remote error: " .. tostring(delay))
                delay = 5
            end

            local wakeAt = os.clock() + delay
            repeat
                task.wait(0.2)
            until not self.running or os.clock() >= wakeAt or self.wakeRequested
            self.wakeRequested = false
        end
    end)
end

function Remote:GetStatusText(): string
    local lines = { "Status: " .. self.status, "Relay: " .. self.url }

    lines[#lines + 1] = "API key: " .. (self.key and "saved (hidden)" or "not set")

    if self.lastSync then
        lines[#lines + 1] = ("Last sync: %ds ago"):format(math.floor(os.clock() - self.lastSync))
    end

    if #self.outbox > 0 then
        lines[#lines + 1] = ("Results waiting to send: %d"):format(#self.outbox)
    end

    return table.concat(lines, "\n")
end

function Remote:Destroy()
    self.running = false
    if self.thread then
        pcall(task.cancel, self.thread)
        self.thread = nil
    end
end

return Remote
