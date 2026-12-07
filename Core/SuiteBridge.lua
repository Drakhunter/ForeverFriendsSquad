-- =========================================================================
-- Core/SuiteBridge.lua
-- Shared Zero-Dependency Runtime Hub (_G.ForeverSuite v1) for:
--   GoHam!, ForeverFriends, ChronicleWeaver, and RlyehUI (Host-Ready).
-- Target Client: World of Warcraft: Forever (Interface: 16001, Client 1.60.1)
-- =========================================================================
local _, ns = ...

local SUITE_VERSION = 1

local existingSuite = _G.ForeverSuite
if type(existingSuite) == "table" and (tonumber(existingSuite.version) or 0) >= SUITE_VERSION then
    ns.Suite = existingSuite
    return
end

local DEFAULT_ORDER = {
    RlyehUI = 5,
    GoHam = 10,
    ForeverFriends = 20,
    ChronicleWeaver = 30,
}

local prev = type(existingSuite) == "table" and existingSuite or {}
local suite = {
    version        = SUITE_VERSION,
    addons         = type(prev.addons) == "table" and prev.addons or {},
    claims         = type(prev.claims) == "table" and prev.claims or {},
    queries        = type(prev.queries) == "table" and prev.queries or {},
    frames         = type(prev.frames) == "table" and prev.frames or {},
    toastFrames    = type(prev.toastFrames) == "table" and prev.toastFrames or {},
    minimapButtons = type(prev.minimapButtons) == "table" and prev.minimapButtons or {},
    listeners      = type(prev.listeners) == "table" and prev.listeners or {},
    pendingSkins   = type(prev.pendingSkins) == "table" and prev.pendingSkins or {},
    uiHost         = type(prev.uiHost) == "table" and prev.uiHost or nil,
}
_G.ForeverSuite = suite
ns.Suite = suite

local combatSkinFrame = nil

local function SafeCall(fn, ...)
    if type(fn) ~= "function" then
        return false
    end
    return pcall(fn, ...)
end

local function IsInCombat()
    local fn = _G.InCombatLockdown
    if type(fn) == "function" then
        local ok, inCombat = pcall(fn)
        return ok and (inCombat == true)
    end
    return false
end

local function FlushPendingSkins()
    if IsInCombat() or not suite.uiHost or type(suite.uiHost.applySkin) ~= "function" then
        return
    end
    local queued = suite.pendingSkins
    suite.pendingSkins = {}
    for _, entry in pairs(queued) do
        if type(entry) == "table" and entry.frame then
            pcall(suite.uiHost.applySkin, entry.addonId, entry.frameKey, entry.frame, entry.kind)
        end
    end
end

local function EnsureCombatSkinFrame()
    if combatSkinFrame then return combatSkinFrame end
    local createFrame = _G.CreateFrame
    if type(createFrame) ~= "function" then return nil end
    local ok, f = pcall(createFrame, "Frame")
    if not ok or not f then return nil end
    combatSkinFrame = f
    if type(f.RegisterEvent) == "function" then
        pcall(f.RegisterEvent, f, "PLAYER_REGEN_ENABLED")
    end
    if type(f.SetScript) == "function" then
        f:SetScript("OnEvent", function()
            FlushPendingSkins()
        end)
    end
    return combatSkinFrame
end

local function QueueOrApplySkin(entry)
    if not suite.uiHost or type(suite.uiHost.applySkin) ~= "function" then
        return
    end
    if IsInCombat() then
        suite.pendingSkins[tostring(entry.addonId) .. ":" .. tostring(entry.frameKey)] = entry
        EnsureCombatSkinFrame()
        return
    end
    pcall(suite.uiHost.applySkin, entry.addonId, entry.frameKey, entry.frame, entry.kind)
end

local function IsAddonOrGlobal(addonName, globalKey)
    local cAddOns = _G.C_AddOns
    if addonName and type(cAddOns) == "table" and type(cAddOns.IsAddOnLoaded) == "function" then
        local ok, loaded = pcall(cAddOns.IsAddOnLoaded, addonName)
        if ok and loaded == true then
            return true
        end
    end
    local legacyLoaded = _G.IsAddOnLoaded
    if addonName and type(legacyLoaded) == "function" then
        local ok, loaded = pcall(legacyLoaded, addonName)
        if ok and loaded == true then
            return true
        end
    end
    if globalKey and _G[globalKey] ~= nil then
        return true
    end
    return false
end

-- -------------------------------------------------------------------------
-- Event Bus
-- -------------------------------------------------------------------------
function suite:On(eventName, handler)
    if type(eventName) ~= "string" or eventName == "" or type(handler) ~= "function" then
        return
    end
    local list = self.listeners[eventName]
    if not list then
        list = {}
        self.listeners[eventName] = list
    end
    for i = 1, #list do
        if list[i] == handler then
            return
        end
    end
    list[#list + 1] = handler
end

function suite:Emit(eventName, ...)
    local list = self.listeners[eventName]
    if type(list) ~= "table" then return end
    local snapshot = {}
    for i = 1, #list do
        snapshot[i] = list[i]
    end
    for i = 1, #snapshot do
        pcall(snapshot[i], ...)
    end
end

-- -------------------------------------------------------------------------
-- Addon Registry & Cross-Addon Navigation
-- -------------------------------------------------------------------------
function suite:RegisterAddon(addonId, descriptor)
    if type(addonId) ~= "string" or addonId == "" or type(descriptor) ~= "table" then
        return nil
    end
    local rec = {
        id         = addonId,
        name       = descriptor.name or addonId,
        shortLabel = descriptor.shortLabel or descriptor.name or addonId,
        colorHex   = descriptor.colorHex or "ffd140",
        icon       = descriptor.icon,
        version    = descriptor.version or "",
        order      = tonumber(descriptor.order) or DEFAULT_ORDER[addonId] or 50,
        slash      = descriptor.slash or "",
        toggle     = descriptor.toggle,
        open       = descriptor.open,
        isShown    = descriptor.isShown,
        getSummary = descriptor.getSummary,
    }
    self.addons[addonId] = rec
    self:Emit("ADDON_REGISTERED", addonId, rec)
    return rec
end

function suite:GetAddon(addonId)
    return self.addons[addonId]
end

function suite:GetAddons(excludeAddonId)
    local out = {}
    for id, rec in pairs(self.addons) do
        if id ~= excludeAddonId then
            out[#out + 1] = rec
        end
    end
    table.sort(out, function(a, b)
        local oa = tonumber(a.order) or 50
        local ob = tonumber(b.order) or 50
        if oa ~= ob then
            return oa < ob
        end
        return tostring(a.id) < tostring(b.id)
    end)
    return out
end

function suite:OpenAddon(addonId, arg)
    local rec = self.addons[addonId]
    if not rec then return false end
    if type(rec.open) == "function" then
        return SafeCall(rec.open, arg)
    end
    if type(rec.toggle) == "function" then
        return SafeCall(rec.toggle)
    end
    return false
end

function suite:ToggleAddon(addonId)
    local rec = self.addons[addonId]
    if not rec then return false end
    if type(rec.toggle) == "function" then
        return SafeCall(rec.toggle)
    end
    if type(rec.open) == "function" then
        return SafeCall(rec.open)
    end
    return false
end

-- -------------------------------------------------------------------------
-- Cross-Addon Query RPC
-- -------------------------------------------------------------------------
function suite:RegisterQuery(addonId, methodName, fn)
    if type(addonId) ~= "string" or type(methodName) ~= "string" or type(fn) ~= "function" then
        return
    end
    if not self.queries[addonId] then
        self.queries[addonId] = {}
    end
    self.queries[addonId][methodName] = fn
end

local function ReturnQueryResults(ok, ...)
    if not ok then
        return nil
    end
    return ...
end

function suite:Query(addonId, methodName, ...)
    local modQueries = self.queries[addonId]
    if type(modQueries) ~= "table" then
        return nil
    end
    local fn = modQueries[methodName]
    if type(fn) ~= "function" then
        return nil
    end
    return ReturnQueryResults(pcall(fn, ...))
end

-- -------------------------------------------------------------------------
-- Feature Ownership & Deduplication Registry
-- -------------------------------------------------------------------------
function suite:ClaimFeature(featureKey, addonId, priority, label)
    if type(featureKey) ~= "string" or featureKey == "" or type(addonId) ~= "string" or addonId == "" then
        return
    end
    if not self.claims[featureKey] then
        self.claims[featureKey] = {}
    end
    self.claims[featureKey][addonId] = {
        owner    = addonId,
        priority = tonumber(priority) or 10,
        label    = label or addonId,
    }
    self:Emit("CLAIM_CHANGED", featureKey, addonId)
end

function suite:ReleaseFeature(featureKey, addonId)
    local group = self.claims[featureKey]
    if type(group) ~= "table" or not group[addonId] then
        return
    end
    group[addonId] = nil
    self:Emit("CLAIM_CHANGED", featureKey, addonId)
end

function suite:GetFeatureOwner(featureKey)
    local group = self.claims[featureKey]
    if type(group) ~= "table" then
        return nil, nil
    end
    local bestOwner, bestRec = nil, nil
    for addonId, rec in pairs(group) do
        if type(rec) == "table" then
            if not bestRec then
                bestOwner = addonId
                bestRec = rec
            else
                local pNew = tonumber(rec.priority) or 0
                local pOld = tonumber(bestRec.priority) or 0
                if pNew > pOld or (pNew == pOld and tostring(addonId) < tostring(bestOwner)) then
                    bestOwner = addonId
                    bestRec = rec
                end
            end
        end
    end
    return bestOwner, bestRec
end

function suite:IsFeatureOwnedByOther(featureKey, myAddonId)
    local ownerId, rec = self:GetFeatureOwner(featureKey)
    if ownerId and ownerId ~= myAddonId then
        return true, ownerId, rec
    end
    return false, ownerId, rec
end

function suite:GetAllClaims()
    local keys = {}
    for key in pairs(self.claims) do
        keys[#keys + 1] = key
    end
    table.sort(keys)

    local out = {}
    for i = 1, #keys do
        local key = keys[i]
        local group = self.claims[key]
        local owner, rec = self:GetFeatureOwner(key)
        local contenders = {}
        if type(group) == "table" then
            for addonId, cRec in pairs(group) do
                contenders[#contenders + 1] = {
                    owner    = addonId,
                    priority = tonumber(cRec.priority) or 0,
                    label    = cRec.label or addonId,
                }
            end
            table.sort(contenders, function(a, b)
                if a.priority ~= b.priority then
                    return a.priority > b.priority
                end
                return tostring(a.owner) < tostring(b.owner)
            end)
        end
        if owner then
            out[#out + 1] = {
                key        = key,
                owner      = owner,
                priority   = rec and rec.priority or 0,
                label      = rec and rec.label or owner,
                contenders = contenders,
            }
        end
    end
    return out
end

-- -------------------------------------------------------------------------
-- Coordinated Toast Lane Manager
-- -------------------------------------------------------------------------
function suite:RegisterToastFrame(addonId, frame, defaultY, height)
    if type(addonId) ~= "string" or not frame then return end
    self.toastFrames[addonId] = {
        frame    = frame,
        defaultY = tonumber(defaultY) or -112,
        height   = tonumber(height) or 68,
    }
end

local function GetFrameScaleSafe(frame)
    if type(frame.GetScale) ~= "function" then
        return 1.0
    end
    local ok, sc = pcall(frame.GetScale, frame)
    sc = ok and tonumber(sc) or 1.0
    if not sc or sc <= 0.1 then
        return 1.0
    end
    return sc
end

local function IsFrameTopCenter(frame)
    if type(frame.GetPoint) ~= "function" then
        return true, nil
    end
    local ok, point, _, relPoint, x, y = pcall(frame.GetPoint, frame, 1)
    if not ok or type(point) ~= "string" then
        return true, nil
    end
    if string.upper(point) ~= "TOP" then
        return false, nil
    end
    if type(relPoint) == "string" and string.upper(relPoint) ~= "TOP" then
        return false, nil
    end
    local nx = tonumber(x) or 0
    local ny = tonumber(y)
    if math.abs(nx) > 180 then
        return false, nil
    end
    if ny and ny < -560 then
        return false, nil
    end
    return true, ny
end

function suite:GetToastYOffset(addonId, baseY)
    local originY = tonumber(baseY) or -112
    if self.uiHost and type(self.uiHost.getToastAnchor) == "function" then
        local ok, customY = pcall(self.uiHost.getToastAnchor, addonId, originY)
        if ok and type(customY) == "number" then
            return customY
        end
    end

    local selfEntry = self.toastFrames[addonId]
    local selfScale = (selfEntry and selfEntry.frame and GetFrameScaleSafe(selfEntry.frame)) or 1.0
    local selfHeight = ((selfEntry and selfEntry.height) or 76) * selfScale

    local occupiedIntervals = {}
    local unknownTopShown = 0
    for otherId, entry in pairs(self.toastFrames) do
        if otherId ~= addonId and type(entry) == "table" and entry.frame then
            local f = entry.frame
            local shown = false
            if type(f.IsShown) == "function" then
                local ok, s = pcall(f.IsShown, f)
                shown = ok and (s == true)
            end
            if shown then
                local isTop, fy = IsFrameTopCenter(f)
                if isTop then
                    if type(fy) == "number" then
                        local fScale = GetFrameScaleSafe(f)
                        local top = fy * fScale
                        local h = (tonumber(entry.height) or 76) * fScale
                        occupiedIntervals[#occupiedIntervals + 1] = {
                            top    = top,
                            bottom = top - h,
                        }
                    else
                        unknownTopShown = unknownTopShown + 1
                    end
                end
            end
        end
    end

    local padding = 14
    local laneStep = 94
    for lane = unknownTopShown, 5 do
        local candidateY = math.max(-520, originY - (lane * laneStep))
        local candTop = candidateY * selfScale
        local candBottom = candTop - selfHeight
        local conflict = false
        for i = 1, #occupiedIntervals do
            local iv = occupiedIntervals[i]
            if candTop > (iv.bottom - padding) and candBottom < (iv.top + padding) then
                conflict = true
                break
            end
        end
        if not conflict then
            return candidateY
        end
    end

    return math.max(-520, originY - ((#occupiedIntervals + unknownTopShown) * laneStep))
end

-- -------------------------------------------------------------------------
-- RlyehUI Host & Frame Skinning Registry
-- -------------------------------------------------------------------------
function suite:RegisterFrame(addonId, frameKey, frame, kind)
    if type(addonId) ~= "string" or type(frameKey) ~= "string" or not frame then
        return
    end
    if not self.frames[addonId] then
        self.frames[addonId] = {}
    end
    local entry = {
        addonId  = addonId,
        frameKey = frameKey,
        frame    = frame,
        kind     = kind or "WINDOW",
    }
    self.frames[addonId][frameKey] = entry

    QueueOrApplySkin(entry)
    self:Emit("FRAME_REGISTERED", addonId, frameKey, frame, entry.kind)
end

function suite:RegisterUIHost(hostDesc)
    if type(hostDesc) ~= "table" then return nil end
    self.uiHost = hostDesc

    if type(hostDesc.applySkin) == "function" then
        for _, frameMap in pairs(self.frames) do
            if type(frameMap) == "table" then
                for _, entry in pairs(frameMap) do
                    if type(entry) == "table" and entry.frame then
                        QueueOrApplySkin(entry)
                    end
                end
            end
        end
    end

    if type(hostDesc.registerMinimapButton) == "function" then
        for addonId, btnDesc in pairs(self.minimapButtons) do
            pcall(hostDesc.registerMinimapButton, addonId, btnDesc)
        end
    end

    self:Emit("UI_HOST_REGISTERED", hostDesc)
    if hostDesc.theme ~= nil then
        self:Emit("THEME_CHANGED", hostDesc.theme, hostDesc)
    end
    return hostDesc
end

function suite:GetUIHost()
    return self.uiHost
end

function suite:ShouldHideMinimapButton(_addonId)
    if self.uiHost and self.uiHost.suppressMinimapButtons == true then
        return true
    end
    return false
end

function suite:RegisterMinimapData(addonId, descriptor)
    if type(addonId) ~= "string" or type(descriptor) ~= "table" then
        return
    end
    self.minimapButtons[addonId] = descriptor
    if self.uiHost and type(self.uiHost.registerMinimapButton) == "function" then
        pcall(self.uiHost.registerMinimapButton, addonId, descriptor)
    end
end

-- -------------------------------------------------------------------------
-- 3rd-Party Read-Only Detection Helper
-- -------------------------------------------------------------------------
local THIRD_PARTY_CHECKS = {
    { id = "ForeverLevelingBiS",       label = "ForeverLevelingBiS",       addon = "ForeverLevelingBiS",       globalKey = "ForeverLevelingBiS_API" },
    { id = "ForeverDungeonJournal",    label = "ForeverDungeonJournal",    addon = "ForeverDungeonJournal",    globalKey = "ForeverDungeonJournal_NS" },
    { id = "ForeverAuras",             label = "ForeverAuras",             addon = "ForeverAuras",             globalKey = "ForeverAuras" },
    { id = "ZygorGuidesViewerForever", label = "Zygor",                    addon = "ZygorGuidesViewerForever", globalKey = "ZGV" },
    { id = "TheSummonersUnion",        label = "SummonersUnion",           addon = "TheSummonersUnion",        globalKey = "SummonersUnionDB" },
    { id = "WhisperMessenger",         label = "WhisperMessenger",         addon = "WhisperMessenger",         globalKey = "WhisperMessengerAPI" },
    { id = "Sparkles_Forever",         label = "Sparkles_Forever",         addon = "Sparkles_Forever",         globalKey = "SparklesDB" },
    { id = "BugSack",                  label = "BugSack / !BugGrabber",    addon = "BugSack",                  globalKey = "BugSack" },
}

function suite:GetDetectedThirdParty()
    local detected = {}
    for i = 1, #THIRD_PARTY_CHECKS do
        local item = THIRD_PARTY_CHECKS[i]
        local hit = IsAddonOrGlobal(item.addon, item.globalKey)
        if not hit and item.id == "ForeverAuras" then
            hit = IsAddonOrGlobal(nil, "WeakAuras")
        elseif not hit and item.id == "WhisperMessenger" then
            hit = IsAddonOrGlobal(nil, "WhisperMessenger_Toggle")
        elseif not hit and item.id == "BugSack" then
            hit = IsAddonOrGlobal("!BugGrabber", "BugGrabber")
        end
        if hit then
            detected[item.id] = true
        end
    end
    return detected
end

function suite:GetDetectedThirdPartyList()
    local detected = self:GetDetectedThirdParty()
    local out = {}
    for i = 1, #THIRD_PARTY_CHECKS do
        local item = THIRD_PARTY_CHECKS[i]
        if detected[item.id] then
            out[#out + 1] = { id = item.id, label = item.label }
        end
    end
    return out
end
