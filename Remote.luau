-- Remote control client: syncs Denzero with the Denzero website (Website/), where users log
-- in with Discord, get their API key and use the dashboard. Protocol: Website/README.md.
--
-- The key goes only to the website, as a Bearer token over HTTPS (plain http is accepted
-- for localhost testing only). Gameplay logic stays in MainLogic: this module only calls
-- GetRemoteSnapshot and HandleRemoteCommand on it.
local HttpService = game:GetService("HttpService")

local Remote = {}
Remote.__index = Remote

local CONFIG = {
    -- UNSET: the deployed website's address, e.g. "https://denzero.example.com". Set it
    -- before publishing the script; users can override it in Config -> Remote Control.
    ServiceUrl = nil,
    CredentialsFolder = "Denzero",
    CredentialsFile = "Denzero/remote.json",
    SyncInterval = 1, -- seconds between syncs while connected
    MaxBackoff = 30, -- seconds, after repeated failures
    CommandTtl = 60, -- commands older than this (server clock) are cancelled as stale
    MaxHandledIds = 500,
    MaxOutbox = 200,
    MaxResultsPerSync = 50,
    MaxCommandsPerSync = 20,
}

local Executor = {}
do
    local env = getfenv(0)
    Executor.Request = env.request or env.http_request
    Executor.ReadFile = env.readfile
    Executor.WriteFile = env.writefile
    Executor.IsFile = env.isfile
    Executor.IsFolder = env.isfolder
    Executor.MakeFolder = env.makefolder
end

-- https anywhere; plain http only to this machine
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

-- Keys from the website: "dz_" followed by 43 base64url characters
local function ValidKey(key: any): boolean
    return type(key) == "string" and #key == 46 and key:match("^dz_[%w_%-]+$") ~= nil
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
    self.url = NormalizeUrl(CONFIG.ServiceUrl)
    self.key = nil
    self.enabled = false

    self.status = "Disabled"
    self.lastError = nil
    self.lastSync = nil
    self.failures = 0
    self.sessionId = HttpService:GenerateGUID(false)

    self.handled = {} -- command id -> true
    self.handledOrder = {}
    self.outbox = {} -- results waiting to be delivered to the website

    self.thread = nil
    self.running = false
    self.wakeRequested = false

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
        self.url = NormalizeUrl(data.url) or self.url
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

function Remote:GetUrl(): string?
    return self.url
end

-- Returns ok, message. The message never contains the key.
function Remote:SetKey(key: any): (boolean, string)
    if type(key) == "string" then
        key = key:match("^%s*(.-)%s*$")
    end

    if not ValidKey(key) then
        return false, "That isn't a Denzero API key. Keys start with dz_ and are 46 characters; copy it from the website."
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
        return false, "Use the website's https:// address (http only works for localhost)."
    end

    self.url = normalized
    self.failures = 0
    self.wakeRequested = true
    self:SaveCredentials()
    return true, "Website address saved."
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
function Remote:AuthedRequest(method: string, path: string, body: string): (any, string?)
    if not Executor.Request then
        return nil, "this executor has no request function"
    end

    local ok, response = pcall(Executor.Request, {
        Url = self.url .. path,
        Method = method,
        Headers = {
            ["Content-Type"] = "application/json",
            ["Authorization"] = "Bearer " .. self.key,
        },
        Body = body,
    })

    if not ok or type(response) ~= "table" then
        return nil, "website unreachable"
    end

    local status = tonumber(response.StatusCode) or 0
    local text = type(response.Body) == "string" and response.Body or ""

    if status == 401 then
        return nil, "unauthorized"
    elseif status == 429 then
        return nil, "rate limited"
    elseif status ~= 200 then
        return nil, "website answered HTTP " .. tostring(status)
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

    local data, err = self:AuthedRequest("POST", "/api/agent/sync", body)
    if not data then
        self.lastError = err
        return false
    end

    -- Delivered: drop exactly what was sent (newer reports stay queued)
    for _ = 1, #sending do
        table.remove(self.outbox, 1)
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

    if not self.url then
        self.status = "No website address set"
        return 1
    end

    if not self.key then
        self.status = "No API key: log in with Discord on the website and copy your key"
        return 1
    end

    if self:Sync() then
        self.failures = 0
        self.status = "Connected"
        return CONFIG.SyncInterval
    end

    self.failures += 1
    local delay = math.min(CONFIG.SyncInterval * 2 ^ math.min(self.failures, 5), CONFIG.MaxBackoff)

    if self.lastError == "unauthorized" then
        self.status = "Unauthorized: the key was revoked or replaced; copy the current one from the website"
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
    local lines = { "Status: " .. self.status, "Website: " .. (self.url or "not set") }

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
