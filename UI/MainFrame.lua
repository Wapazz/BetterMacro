local _, ns = ...
local W, U, G, E, S, D, T, L = ns.W, ns.U, ns.Generator, ns.Explainer, ns.Storage, ns.Data, ns.Templates, ns.L
local H, Sh = ns.History, ns.Share

local MF = {}
ns.MainFrame = MF

local state = { macro = nil, index = nil, scope = "general", live = nil, liveSig = "" }
ns.state = state

-- Undo history. A "lineage" is one macro being worked on: it starts when a macro
-- is opened or created, and idents[lineage] remembers which saved macro it is
-- (nil while it has never been saved). Undo steps carry their lineage, so going
-- back across "New macro" or a template click finds the right slot again by
-- name, even if the slot numbers moved in between.
state.hist = H.New()
state.lineage = 0
state.idents = {}

local function newLineage(identity)
    state.lineage = state.lineage + 1
    state.idents[state.lineage] = identity
end

local BACKDROP_TEMPLATE = BackdropTemplateMixin and "BackdropTemplate" or nil
local QUESTION_TEX = "Interface\\Icons\\INV_Misc_QuestionMark"

local f -- main frame
local ui = {}

local WHITE = "Interface\\Buttons\\WHITE8X8"
local MAX_LEN = 255
-- Layout: list on the left, macro header + blocks in the centre, palette on the right.
local FRAME_W, FRAME_H = 1200, 760
local LEFT_W, RIGHT_W = 228, 220
local CENTER_X = LEFT_W + 20
local CENTER_W = FRAME_W - CENTER_X - RIGHT_W - 26
local CONTENT_W = CENTER_W - 26
local HEADER_Y, HEADER_H = -30, 70
local BUILDER_Y = HEADER_Y - HEADER_H - 6
local TOOLBAR_Y = -(FRAME_H - 150)
local TEXT_Y = TOOLBAR_Y - 30
local EXPLAIN_W = 560

------------------------------------------------------------------ status line
-- A message stays 5 s, then the live test summary takes the line back.
local statusUntil = 0
function MF.Status(msg, r, g, b)
    if not ui.status then return end
    ui.status:SetText(msg or "")
    ui.status:SetTextColor(r or 0.8, g or 0.8, b or 0.8)
    statusUntil = GetTime() + 5
end

------------------------------------------------------------------ list
local function scopeList()
    local general, character = S.List()
    return general, character
end

function MF.RefreshList()
    if not f then return end
    local identity = state.idents[state.lineage]
    if identity then state.index = S.ResolveIdentity(identity) end
    local general, character = scopeList()
    local maxA, maxC = S.Limits()
    ui.tabG:SetLabel(("%s %d/%d"):format(L.GENERAL, #general, maxA), false)
    ui.tabC:SetLabel(("%s %d/%d"):format(L.CHARACTER, #character, maxC), false)
    ui.tabG:SetStyle(state.scope == "general" and "accent" or "off")
    ui.tabC:SetStyle(state.scope == "character" and "accent" or "off")
    ui.tabC:ClearAllPoints()
    ui.tabC:SetPoint("LEFT", ui.tabG, "RIGHT", 4, 0)

    local list = state.otherCharacter and S.CharacterMacros(state.otherCharacter)
        or ((state.scope == "character") and character or general)
    local query = ui.listSearch and U.trim(ui.listSearch:GetText()):lower() or ""
    if query ~= "" then
        local kept = {}
        for _, m in ipairs(list) do
            -- Snapshots of other characters hold models, not text
            local body = m.body or (m.lines and G.Build(m)) or ""
            if (m.name or ""):lower():find(query, 1, true) or body:lower():find(query, 1, true) then
                kept[#kept + 1] = m
            end
        end
        list = kept
    end
    ui.otherLabel:SetText(state.otherCharacter or L.OTHER_CHARACTERS)
    local content = ui.listScroll.content
    for _, r in ipairs(ui.listRows) do r:Hide() end
    for i, m in ipairs(list) do
        local r = ui.listRows[i]
        if not r then
            r = W.Flat(content, true)
            ui.listRows[i] = r
        end
        r:SetPoint("TOPLEFT", 0, -(i - 1) * 22)
        r:SetSize(content:GetWidth(), 20)
        r:SetStyle(not state.otherCharacter and m.index == state.index and "accent" or "ghost")
        r.icon:SetTexture(m.icon or QUESTION_TEX)
        r.label:SetText(m.name)
        r.label:SetTextColor(1, 1, 1)
        r:SetScript("OnClick", function()
            if state.otherCharacter then
                if ns.locked then return end
                local copy = U.copy(m)
                state.scope, state.otherCharacter = "character", nil
                MF.New(copy)
                MF.Status(L.OTHER_COPY_HINT, 0.6, 0.8, 1)
            else
                MF.Select(m.index)
            end
        end)
        r:Show()
    end
    content:SetHeight(math.max(10, #list * 22))
    ui.listEmpty:SetText(query ~= "" and L.LIST_NO_MATCH or L.EMPTY_LIST)
    ui.listEmpty:SetShown(#list == 0)
end

------------------------------------------------------------------ explanation
local function explainRow(i)
    local fs = ui.explainRows[i]
    if not fs then
        fs = W.Text(ui.explainScroll.content, "GameFontHighlightSmall")
        fs:SetWidth(EXPLAIN_W - 60)
        fs:SetWordWrap(true)
        ui.explainRows[i] = fs
    end
    fs:ClearAllPoints()
    fs:Show()
    return fs
end

local function renderExplanation(text)
    local m = state.macro
    local items, warnings = E.Explain(m, {
        text = text, nature = D.Nature, slotName = D.SlotRealName, checkName = true,
    })
    for _, fs in ipairs(ui.explainRows) do fs:Hide() end
    ui.explainMap = {}
    local y, n = 0, 0
    local function put(str, font, color, item)
        n = n + 1
        local fs = explainRow(n)
        fs:SetFontObject(font)
        fs:SetText(str)
        fs:SetTextColor(unpack(color))
        fs:SetPoint("TOPLEFT", (item and item.kind ~= "header" and item.line) and 10 or 2, -y)
        fs.baseColor = color
        y = y + fs:GetStringHeight() + 5
        if item then ui.explainMap[#ui.explainMap + 1] = { item = item, fs = fs } end
    end
    for _, w in ipairs(warnings) do put("! " .. w, "GameFontHighlightSmall", { 1, 0.62, 0.25 }) end
    if #warnings > 0 then y = y + 4 end
    for _, it in ipairs(items) do
        if it.kind == "header" then
            put(it.text, "GameFontNormalSmall", { 1, 0.82, 0 }, it)
        elseif it.kind == "note" then
            put(it.text, "GameFontHighlightSmall", { 0.62, 0.62, 0.66 }, it)
        else
            put(it.text, "GameFontHighlightSmall", it.unreachable and { 0.5, 0.5, 0.5 } or { 0.95, 0.95, 0.95 }, it)
        end
    end
    ui.explainScroll.content:SetHeight(math.max(10, y))
end

local function applyLiveToExplanation()
    if not ui.explainMap then return end
    for _, e in ipairs(ui.explainMap) do
        local it = e.item
        local active = it.kind == "branch" and it.branch and state.live and state.live[it.line]
            and state.live[it.line].branch == it.branch
        if active then e.fs:SetTextColor(0.45, 1, 0.45) else e.fs:SetTextColor(unpack(e.fs.baseColor)) end
    end
end

function MF.UpdateLiveText()
    if not ui.status then return end
    if ns.locked then
        ui.status:SetText(L.LIVE_COMBAT)
        ui.status:SetTextColor(1, 0.5, 0.3)
        return
    end
    local parts = {}
    local m = state.macro
    for li in ipairs(m and m.lines or {}) do
        local r = state.live and state.live[li]
        if r then
            if r.branch then
                local s = L.LIVE_BRANCH:format(li, r.branch)
                local name = ns.Explainer.UnitName(r.unit)
                if name and not name:find("^UNIT_") then s = s .. L.LIVE_ON:format(name) end
                parts[#parts + 1] = s
            else
                parts[#parts + 1] = L.LIVE_NONE:format(li)
            end
        end
    end
    ui.status:SetText(#parts > 0 and (L.LIVE .. table.concat(parts, " | ")) or "")
    ui.status:SetTextColor(0.45, 1, 0.45)
end

local function tickLive()
    if not state.macro then return end
    local ev = ns.Evaluator.Evaluate(state.macro)
    local sig = {}
    for li, r in pairs(ev) do sig[#sig + 1] = li .. ":" .. tostring(r.branch) .. ":" .. tostring(r.unit) end
    table.sort(sig)
    sig = table.concat(sig, ",")
    local sigChanged = sig ~= state.liveSig
    if sigChanged then
        state.liveSig = sig
        state.live = ev
        ns.Builder.SetLive(ev)
        applyLiveToExplanation()
    end
    if GetTime() > statusUntil and statusUntil ~= -1 then
        statusUntil = -1
        MF.UpdateLiveText()
    elseif statusUntil == -1 and sigChanged then
        MF.UpdateLiveText()
    end
end

------------------------------------------------------------------ refresh
local function iconTexture(m)
    if not m.icon or m.icon == U.DEFAULT_ICON then return QUESTION_TEX end
    return D.IconTexture(m.icon)
end

-- Length gauge: green, orange when close to the limit, red when over it.
local function updateGauge(n)
    local r, g, b = 0.45, 1, 0.45
    if n > MAX_LEN then r, g, b = 1, 0.3, 0.3
    elseif n > 230 then r, g, b = 1, 0.75, 0.2 end
    ui.gauge:SetValue(math.min(n, MAX_LEN))
    ui.gauge:SetStatusBarColor(r, g, b)
    if n > MAX_LEN then
        ui.count:SetText(L.GAUGE_OVER:format(n, MAX_LEN, n - MAX_LEN))
    else
        ui.count:SetText(L.GAUGE_LEFT:format(n, MAX_LEN, MAX_LEN - n))
    end
    ui.count:SetTextColor(r, g, b)
end

local function setEnabled(b, on)
    if on then b:Enable() else b:Disable() end
end

local function updateUndoButtons()
    if not ui.undo then return end
    setEnabled(ui.undo, not ns.locked and H.CanUndo(state.hist))
    setEnabled(ui.redo, not ns.locked and H.CanRedo(state.hist))
end

-- A text box being edited only writes into the macro when it loses focus:
-- make it do so before we save, share or undo.
local function commitFocus()
    local e = GetCurrentKeyBoardFocus and GetCurrentKeyBoardFocus()
    if e and e.ClearFocus then e:ClearFocus() end
end

function MF.Refresh()
    if not f or not state.macro then return end
    local m = state.macro
    if not ui.name:HasFocus() then ui.name:SetText(m.name or "") end
    ui.tooltipCheck:SetChecked(m.showtooltip and true or false)
    ui.scopeG:SetStyle(m.perChar and "off" or "accent")
    ui.scopeC:SetStyle(m.perChar and "accent" or "off")
    ui.rankCheck:SetChecked(m.downrank ~= false) -- on unless turned off
    ui.icon:SetNormalTexture(iconTexture(m))

    ns.Builder.Render(ui.builderScroll.content, {
        macro = m,
        changed = MF.Refresh,
        openPicker = ns.Picker.Open,
        live = state.live,
    }, CONTENT_W)

    local text = G.Build(m)
    ui.text:SetText((text:gsub("|", "||")))
    updateGauge(#text)
    ui.compress:SetShown(#text > MAX_LEN and not m.compact)
    H.Record(state.hist, m, nil, state.lineage)
    updateUndoButtons()
    renderExplanation(text)
    applyLiveToExplanation()
    state.liveSig = "" -- force a live update on next tick
end

------------------------------------------------------------------ actions
-- Guarded: a popup module that failed to load must never stop the editor
-- from drawing (a file added to the .toc only loads after a game restart).
local function closePopups()
    if ns.Picker then ns.Picker.Close() end
    if ns.IconPicker then ns.IconPicker.Close() end
end

function MF.Select(index)
    local m, imported = S.Load(index)
    if not m then return end
    state.macro, state.index, state.otherCharacter = m, index, nil
    state.scope = m.perChar and "character" or "general"
    newLineage(S.Identity(index))
    closePopups()
    MF.Refresh()
    MF.RefreshList()
    if imported and #m.lines > 0 then MF.Status(L.IMPORTED, 0.6, 0.8, 1) end
end

function MF.New(macro)
    state.macro = macro or U.NewMacro("")
    state.otherCharacter = nil
    state.macro.perChar = (state.scope == "character")
    state.index = nil
    newLineage(nil)
    closePopups()
    MF.Refresh()
    MF.RefreshList()
    ui.name:SetFocus()
end

-- Opens the editor on a new, unsaved macro built elsewhere (catalog, ...).
function MF.OpenNew(macro, hint)
    MF.Open()
    MF.New(macro)
    if hint then MF.Status(hint, 0.6, 0.8, 1) end
end

function MF.Duplicate()
    if ns.locked or not state.macro then return end
    commitFocus()
    local copy = U.copy(state.macro)
    copy.name = ""
    state.scope = copy.perChar and "character" or "general"
    MF.New(copy)
    MF.Status(L.DUPLICATE_HINT, 0.6, 0.8, 1)
end

function MF.AddLine(line)
    if ns.locked or not state.macro then return end
    table.insert(state.macro.lines, line)
    MF.Refresh()
    if C_Timer then
        C_Timer.After(0, function()
            ui.builderScroll:SetVerticalScroll(ui.builderScroll:GetVerticalScrollRange())
        end)
    end
end

function MF.Save()
    commitFocus()
    local identity = state.idents[state.lineage]
    local index, err
    if identity then
        index, err = S.ResolveIdentity(identity)
        if not index then MF.Status(err, 1, 0.35, 0.35); return end
    end
    local idx
    idx, err = S.Save(state.macro, index)
    if idx then
        state.index = idx
        state.scope = state.macro.perChar and "character" or "general"
        state.idents[state.lineage] = S.Identity(idx)
        MF.Status(L.SAVED, 0.45, 1, 0.45)
        MF.RefreshList()
    else
        MF.Status(err, 1, 0.35, 0.35)
    end
end

StaticPopupDialogs["BETTERMACRO_DELETE"] = {
    text = "%s",
    button1 = YES or "Yes",
    button2 = NO or "No",
    OnAccept = function(_, data)
        if not data or state.lineage ~= data.lineage or state.idents[state.lineage] ~= data.identity then return end
        local index, err = S.ResolveIdentity(data.identity)
        if not index then MF.Status(err, 1, 0.35, 0.35); return end
        local ok
        ok, err = S.Delete(index)
        if not ok then MF.Status(err or L.ERR_MACRO_CHANGED, 1, 0.35, 0.35); return end
        state.idents[state.lineage] = nil
        MF.New()
    end,
    timeout = 0, whileDead = true, hideOnEscape = true, preferredIndex = 3,
}

function MF.Delete()
    if ns.locked then return end
    local identity = state.idents[state.lineage]
    if not identity then MF.New() return end
    local index, err = S.ResolveIdentity(identity)
    if not index then MF.Status(err, 1, 0.35, 0.35); return end
    StaticPopup_Show("BETTERMACRO_DELETE", L.CONFIRM_DELETE:format(identity.name or ""), nil,
        { identity = identity, lineage = state.lineage })
end

------------------------------------------------------------------ undo, history, sharing
local function applyStep(macro, lineage)
    if not macro then return end
    state.macro, state.lineage = macro, lineage
    local id = state.idents[lineage]
    state.index = id and S.ResolveIdentity(id) or nil
    if state.index then state.scope = id.perChar and "character" or "general" end
    closePopups()
    W.CloseMenu()
    MF.Refresh()
    MF.RefreshList()
end

function MF.Undo()
    if ns.locked or not state.macro then return end
    commitFocus()
    if not H.CanUndo(state.hist) then MF.Status(L.UNDO_NONE, 0.8, 0.8, 0.8) return end
    applyStep(H.Undo(state.hist))
end

function MF.Redo()
    if ns.locked or not state.macro then return end
    commitFocus()
    if not H.CanRedo(state.hist) then MF.Status(L.REDO_NONE, 0.8, 0.8, 0.8) return end
    applyStep(H.Redo(state.hist))
end

local function stamp(t)
    return (date and t and t > 0) and date("%d/%m %H:%M", t) or "?"
end

-- Puts an earlier version back in the editor. Nothing is written to the game
-- until the player saves, and the swap itself can be undone.
local function restoreVersion(v)
    local m = U.copy(v.m)
    m.name, m.perChar = state.macro.name, state.macro.perChar
    state.macro = m
    closePopups()
    MF.Refresh()
    MF.Status(L.HIST_RESTORED, 0.6, 0.8, 1)
end

local function historyMenu(owner)
    commitFocus()
    local items = {}
    local identity = state.idents[state.lineage]
    if identity then
        local err
        state.index, err = S.ResolveIdentity(identity)
        if not state.index then MF.Status(err, 1, 0.35, 0.35); return end
    end
    if state.index then
        local saved = S.Load(state.index)
        if saved and G.Build(saved) ~= G.Build(state.macro) then
            items[#items + 1] = { text = L.HIST_SAVED, value = function() restoreVersion({ m = saved }) end }
        end
        for _, v in ipairs(S.Versions(state.index)) do
            items[#items + 1] = {
                text = L.HIST_VERSION:format(stamp(v.t), #(v.body or "")),
                value = function() restoreVersion(v) end,
            }
        end
    end
    for _, v in ipairs(S.Trash()) do
        items[#items + 1] = {
            text = L.HIST_DELETED:format((v.name or ""):gsub("|", "||"), stamp(v.t)),
            value = function()
                state.scope = v.perChar and "character" or "general"
                MF.New(U.copy(v.m))
                MF.Status(L.HIST_UNDELETED, 0.6, 0.8, 1)
            end,
        }
    end
    if #items == 0 then MF.Status(L.HIST_EMPTY, 0.8, 0.8, 0.8) return end
    W.OpenMenu(owner, items, function(run) run() end)
end

function MF.Share()
    if not state.macro then return end
    commitFocus()
    if #state.macro.lines == 0 then MF.Status(L.SHARE_EMPTY, 1, 0.75, 0.2) return end
    -- A share code carries the macro text, which can't hold a hole
    if U.HasHoles(state.macro) then MF.Status(L.SHARE_HOLES, 1, 0.75, 0.2) return end
    ns.ShareFrame.ShowExport(Sh.Encode(state.macro))
end

-- Opens a shared macro as a new, unsaved macro. Returns true, or false + message.
function MF.Import(code)
    if ns.locked then return false, L.ERR_COMBAT_EDIT end
    local m, rawLines = Sh.Decode(code)
    if not m then return false, L[rawLines] end
    MF.New(m)
    if rawLines > 0 then
        MF.Status(L.IMPORT_RAW:format(rawLines), 1, 0.75, 0.2)
    else
        MF.Status(L.IMPORT_OK, 0.45, 1, 0.45)
    end
    return true
end

-- Ctrl+Z / Ctrl+Y only while the window is open and out of combat. They are
-- override bindings (cleared when the window closes), so the keys keep their
-- normal use the rest of the time and the window never swallows other keys.
local function syncBindings()
    if not f or not ClearOverrideBindings or (InCombatLockdown and InCombatLockdown()) then return end
    pcall(ClearOverrideBindings, f)
    if f:IsShown() and not ns.locked and SetOverrideBindingClick then
        pcall(SetOverrideBindingClick, f, true, "CTRL-Z", "BetterMacroUndoKey")
        pcall(SetOverrideBindingClick, f, true, "CTRL-Y", "BetterMacroRedoKey")
        pcall(SetOverrideBindingClick, f, true, "CTRL-SHIFT-Z", "BetterMacroRedoKey")
    end
end

local function keyButton(name, run)
    local b = CreateFrame("Button", name, f)
    b:RegisterForClicks("AnyDown", "AnyUp")
    -- Depending on the client a key press sends "down", "up" or both: act once per press.
    local sawDown = false
    b:SetScript("OnClick", function(_, _, down)
        if down then
            sawDown = true
            run()
        else
            if not sawDown then run() end
            sawDown = false
        end
    end)
    return b
end

-- Icons offered first in the picker: "automatic", then those of the spells
-- and items the macro uses.
local function iconSuggestions()
    local out = { { value = U.DEFAULT_ICON, texture = QUESTION_TEX, label = L.ICON_AUTO } }
    local seen = {}
    local function addAction(a)
        if not a or U.IsHole(a) then return end
        local ic = D.Icon(a)
        if ic and ic ~= 134400 and not seen[ic] then
            seen[ic] = true
            out[#out + 1] = { value = ic, label = D.Label(a) }
        end
    end
    addAction(state.macro.tooltipAction)
    for _, b in ipairs(state.macro.tooltipBranches or {}) do addAction(b.action) end
    for _, line in ipairs(state.macro.lines) do
        for _, b in ipairs(line.branches or {}) do addAction(b.action) end
        for _, a in ipairs(line.steps or {}) do addAction(a) end
        addAction(line.action)
    end
    return out
end

local function openIconPicker(owner)
    if ns.locked or not state.macro then return end
    if not ns.IconPicker then MF.Status(L.RESTART_NEEDED, 1, 0.75, 0.2) return end
    commitFocus()
    ns.Picker.Close()
    ns.IconPicker.Open(owner, state.macro.icon, iconSuggestions(), function(v)
        state.macro.icon = v
        MF.Refresh()
    end)
end

local function saveTemplate()
    if ns.locked or not state.macro then return end
    commitFocus()
    if U.trim(state.macro.name) == "" then MF.Status(L.ERR_NAME, 1, 0.35, 0.35); return end
    for _, template in ipairs(S.Templates()) do
        if template.name == U.trim(state.macro.name) then
            StaticPopup_Show("BETTERMACRO_TEMPLATE_REPLACE", state.macro.name)
            return
        end
    end
    S.SaveTemplate(state.macro)
    ui.refreshTemplates()
    MF.Status(L.TEMPLATE_SAVED, 0.45, 1, 0.45)
end

local function shareMenu(owner)
    W.OpenMenu(owner, {
        { text = L.SHARE_CODE, value = MF.Share },
        { text = L.SAVE_TEMPLATE, value = saveTemplate },
    }, function(run) run() end)
end

function MF.SetLocked(locked)
    ns.locked = locked
    if not f then return end
    ui.lock:SetShown(locked)
    for _, b in ipairs({ ui.save, ui.delete, ui.duplicate }) do setEnabled(b, not locked) end
    ui.name:EnableMouse(not locked)
    if locked then ui.name:ClearFocus(); W.CloseMenu(); closePopups(); ns.ShareFrame.Hide() end
    updateUndoButtons()
    -- PLAYER_REGEN_DISABLED fires just before the combat lockdown, so the keys
    -- can still be given back here; they are set again when combat ends.
    syncBindings()
    MF.UpdateLiveText()
end

------------------------------------------------------------------ creation
local function sectionTitle(text, x, y)
    local fs = W.Text(f, "GameFontNormal", text)
    fs:SetPoint("TOPLEFT", x, y)
    return fs
end

local function createLeft()
    local tabW = (LEFT_W - 4) / 2
    ui.tabG = W.Flat(f)
    ui.tabG:SetSize(tabW, 20)
    ui.tabG:SetPoint("TOPLEFT", 10, -34)
    ui.tabG:SetScript("OnClick", function() state.scope = "general"; state.otherCharacter = nil; MF.RefreshList() end)
    ui.tabC = W.Flat(f)
    ui.tabC:SetSize(tabW, 20)
    ui.tabC:SetScript("OnClick", function() state.scope = "character"; state.otherCharacter = nil; MF.RefreshList() end)

    local others = W.Flat(f)
    others:SetSize(LEFT_W, 20)
    others:SetPoint("TOPLEFT", 10, -58)
    others:SetStyle("plain")
    ui.otherLabel = others.label
    others:SetScript("OnClick", function(self)
        local items = {}
        for _, name in ipairs(S.OtherCharacters()) do
            items[#items + 1] = { text = name, value = name, checked = name == state.otherCharacter }
        end
        if #items == 0 then MF.Status(L.OTHER_EMPTY, 1, 0.75, 0.2); return end
        W.OpenMenu(self, items, function(name)
            state.scope, state.otherCharacter = "character", name
            MF.RefreshList()
        end)
    end)
    W.Tooltip(others, L.OTHER_CHARACTERS, L.OTHER_TIP)

    -- Search by name or by macro text ("Heal" finds every macro that casts it)
    ui.listSearch = W.Edit(f, LEFT_W - 6, 20)
    ui.listSearch:SetPoint("TOPLEFT", 15, -82)
    local hint = W.Text(ui.listSearch, "GameFontDisableSmall", L.LIST_SEARCH)
    hint:SetPoint("LEFT", 2, 0)
    ui.listSearch:SetScript("OnTextChanged", function(self)
        hint:SetShown(self:GetText() == "")
        MF.RefreshList()
    end)
    ui.listSearch:SetScript("OnEscapePressed", function(self) self:SetText(""); self:ClearFocus() end)

    local panel = W.Panel(f)
    panel:SetPoint("TOPLEFT", 10, -106)
    panel:SetSize(LEFT_W, FRAME_H - 106 - 44)
    ui.listScroll = W.Scroll(panel, LEFT_W, FRAME_H - 106 - 52)
    ui.listScroll:SetPoint("TOPLEFT", 4, -4)
    ui.listRows = {}
    ui.listEmpty = W.Text(panel, "GameFontDisableSmall", L.EMPTY_LIST)
    ui.listEmpty:SetPoint("TOP", 0, -12)

    local half = (LEFT_W - 4) / 2
    local new = W.Button(f, L.NEW, half, 24)
    new:SetPoint("BOTTOMLEFT", 10, 12)
    new:SetScript("OnClick", function() if not ns.locked then MF.New() end end)
    local import = W.Button(f, L.IMPORT, half, 24)
    import:SetPoint("LEFT", new, "RIGHT", 4, 0)
    import:SetScript("OnClick", function() if not ns.locked then ns.ShareFrame.ShowImport(MF.Import) end end)
    W.Tooltip(import, L.IMPORT, L.IMPORT_TIP)
end

-- Macro header: everything that describes the macro as a whole (icon, name,
-- scope, options) and what you can do with it (share, read what it does).
local function createHeader()
    local hp = W.Panel(f)
    hp:SetPoint("TOPLEFT", CENTER_X, HEADER_Y)
    hp:SetSize(CENTER_W, HEADER_H)
    W.Backdrop(hp, { 0.08, 0.08, 0.10, 0.95 }, { 0.32, 0.32, 0.36, 1 })
    ui.header = hp

    -- Icon in a frame; click opens the icon picker, drag puts the macro on a bar
    local iconBox = W.Panel(hp)
    iconBox:SetPoint("TOPLEFT", 9, -9)
    iconBox:SetSize(52, 52)
    W.Backdrop(iconBox, { 0, 0, 0, 0.6 }, { 0.5, 0.5, 0.55, 1 })
    local icon = W.IconButton(iconBox, 48, QUESTION_TEX)
    icon:SetPoint("CENTER")
    icon:RegisterForDrag("LeftButton")
    icon:SetScript("OnClick", function(self) openIconPicker(self) end)
    icon:SetScript("OnDragStart", function()
        if ns.locked then return end
        local identity = state.idents[state.lineage]
        if not identity then MF.Status(L.SAVE_FIRST, 1, 0.75, 0.2) return end
        local index, err = S.ResolveIdentity(identity)
        if not index then MF.Status(err, 1, 0.35, 0.35); return end
        state.index = index
        PickupMacro(state.index)
    end)
    W.Tooltip(icon, L.ICON_PICK, L.ICON_TIP)
    ui.icon = icon

    local nameLabel = W.Text(hp, "GameFontDisableSmall", L.NAME)
    nameLabel:SetPoint("TOPLEFT", 72, -9)
    ui.name = W.Edit(hp, 210, 20)
    ui.name:SetPoint("TOPLEFT", 77, -21)
    ui.name:SetMaxLetters(16)
    ui.name:SetScript("OnTextChanged", function(self, userInput)
        if userInput and state.macro then
            state.macro.name = self:GetText()
            renderExplanation(G.Build(state.macro))
            applyLiveToExplanation()
            H.Record(state.hist, state.macro, "name", state.lineage)
            updateUndoButtons()
        end
    end)

    -- Second row: scope (General | Character), then the options
    local function setScope(perChar)
        if ns.locked or not state.macro then return end
        if (state.macro.perChar and true or false) == perChar then return end
        state.macro.perChar = perChar
        ui.scopeG:SetStyle(perChar and "off" or "accent")
        ui.scopeC:SetStyle(perChar and "accent" or "off")
        H.Record(state.hist, state.macro, nil, state.lineage)
        updateUndoButtons()
    end
    ui.scopeG = W.Flat(hp)
    ui.scopeG:SetLabel(L.GENERAL, 76)
    ui.scopeG:SetPoint("TOPLEFT", 72, -44)
    ui.scopeG:SetScript("OnClick", function() setScope(false) end)
    W.Tooltip(ui.scopeG, L.SCOPE, L.SCOPE_TIP)
    ui.scopeC = W.Flat(hp)
    ui.scopeC:SetLabel(L.CHARACTER, 76)
    ui.scopeC:SetPoint("LEFT", ui.scopeG, "RIGHT", 2, 0)
    ui.scopeC:SetScript("OnClick", function() setScope(true) end)
    W.Tooltip(ui.scopeC, L.SCOPE, L.SCOPE_TIP)

    ui.tooltipCheck = W.Check(hp, L.SHOWTOOLTIP_CB)
    ui.tooltipCheck:SetPoint("LEFT", ui.scopeC, "RIGHT", 14, 0)
    ui.tooltipCheck:SetScript("OnClick", function(self)
        if ns.locked then self:SetChecked(state.macro.showtooltip) return end
        if self:GetChecked() then state.macro.showtooltip = true else U.ClearTooltip(state.macro) end
        MF.Refresh()
    end)
    W.Tooltip(ui.tooltipCheck, L.K_TOOLTIP, L.SHOWTOOLTIP)

    ui.rankCheck = W.Check(hp, L.RANK_TITLE)
    ui.rankCheck:SetPoint("LEFT", ui.tooltipCheck.text, "RIGHT", 14, 0)
    ui.rankCheck:SetScript("OnClick", function(self)
        if ns.locked then self:SetChecked(state.macro.downrank ~= false); return end
        state.macro.downrank = self:GetChecked() and true or false
        MF.Refresh()
    end)
    W.Tooltip(ui.rankCheck, L.RANK_TITLE, L.RANK_TIP)

    -- Right side: what the macro does, and the share menu. Both only read the
    -- macro, so they sit above the combat lock and stay usable in combat.
    local explain = W.Button(hp, L.EXPLAIN, 180, 22)
    explain:SetPoint("TOPRIGHT", -10, -10)
    explain:SetFrameLevel(f:GetFrameLevel() + 60)
    explain:SetScript("OnClick", function()
        ui.explainFrame:SetShown(not ui.explainFrame:IsShown())
    end)

    local share = W.Button(hp, L.MORE, 110, 22)
    share:SetPoint("RIGHT", explain, "LEFT", -6, 0)
    share:SetFrameLevel(f:GetFrameLevel() + 60)
    local fs = share:GetFontString()
    if fs then fs:ClearAllPoints(); fs:SetPoint("CENTER", -7, 0) end
    local arrow = share:CreateTexture(nil, "OVERLAY")
    arrow:SetSize(14, 14)
    arrow:SetPoint("RIGHT", -6, 0)
    arrow:SetTexture("Interface\\ChatFrame\\UI-ChatIcon-ScrollDown-Up")
    share:SetScript("OnClick", function(self) shareMenu(self) end)
    W.Tooltip(share, L.MORE, L.MORE_TIP)
end

local function addLineMenu(owner)
    local items = {
        { text = L.K_CAST, value = function() return U.NewCastLine("cast") end },
        { text = L.K_USE, value = function() return U.NewCastLine("use") end },
        { text = L.K_EQUIP, value = function() return U.NewCastLine("equip") end },
        { text = L.K_EQUIPSET, value = function() return U.NewCastLine("equipset") end },
        { text = L.K_SEQ, value = U.NewSequenceLine },
        { text = L.K_CASTRANDOM, value = function() local l = U.NewSequenceLine(); l.random = "cast"; return l end },
        { text = L.K_CMD, value = function() return U.NewCommandLine("startattack") end },
        { text = L.K_RAW, value = function() return U.NewRawLine("") end },
    }
    W.OpenMenu(owner, items, function(make) MF.AddLine(make()) end)
end

local function createCenter()
    local panel = W.Panel(f)
    -- Both are negative offsets from the top: the gap between them is the height
    local builderH = BUILDER_Y - TOOLBAR_Y - 6
    panel:SetPoint("TOPLEFT", CENTER_X, BUILDER_Y)
    panel:SetSize(CENTER_W, builderH)
    ui.builderScroll = W.Scroll(panel, CENTER_W - 4, builderH - 8)
    ui.builderScroll:SetPoint("TOPLEFT", 4, -4)
    ui.builderPanel = panel

    local add = W.Button(f, L.ADD_LINE, 110, 22)
    add:SetPoint("TOPLEFT", CENTER_X, TOOLBAR_Y)
    add:SetScript("OnClick", function(self) if not ns.locked then addLineMenu(self) end end)

    ui.redo = W.Button(f, L.REDO, 80, 22)
    ui.redo:SetPoint("TOPRIGHT", f, "TOPLEFT", CENTER_X + CENTER_W, TOOLBAR_Y)
    ui.redo:SetScript("OnClick", MF.Redo)
    W.Tooltip(ui.redo, L.REDO, L.REDO_TIP)
    ui.undo = W.Button(f, L.UNDO, 80, 22)
    ui.undo:SetPoint("RIGHT", ui.redo, "LEFT", -4, 0)
    ui.undo:SetScript("OnClick", MF.Undo)
    W.Tooltip(ui.undo, L.UNDO, L.UNDO_TIP)
    -- History button hidden for now (not working yet); historyMenu() is kept for later.

    local ep = CreateFrame("Frame", "BetterMacroExplanationFrame", f, BACKDROP_TEMPLATE)
    ep:SetSize(EXPLAIN_W, 380)
    ep:SetPoint("CENTER")
    ep:SetFrameStrata("DIALOG")
    ep:EnableMouse(true)
    W.Backdrop(ep, { 0.04, 0.04, 0.05, 0.98 }, { 0.45, 0.45, 0.5, 1 })
    ep:Hide()
    tinsert(UISpecialFrames, "BetterMacroExplanationFrame")
    local title = W.Text(ep, "GameFontNormal", L.EXPLAIN)
    title:SetPoint("TOPLEFT", 14, -12)
    local close = CreateFrame("Button", nil, ep, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", 2, 2)
    ui.explainScroll = W.Scroll(ep, EXPLAIN_W - 20, 332)
    ui.explainScroll:SetPoint("TOPLEFT", 10, -34)
    ui.explainRows = {}
    ui.explainFrame = ep

    local tt = W.Text(f, "GameFontDisableSmall", L.TEXT)
    tt:SetPoint("TOPLEFT", CENTER_X, TEXT_Y)
    ui.count = W.Text(f, "GameFontHighlightSmall")
    ui.count:SetPoint("TOPRIGHT", f, "TOPLEFT", CENTER_X + CENTER_W, TEXT_Y)

    -- Gauge of the 255 characters WoW allows, between the label and the count
    local track = W.Panel(f)
    track:SetPoint("TOPLEFT", CENTER_X + 104, TEXT_Y - 1)
    track:SetSize(CENTER_W - 104 - 150, 10)
    W.Backdrop(track, { 0.09, 0.09, 0.11, 0.95 }, { 0.3, 0.3, 0.33, 1 })
    ui.gauge = CreateFrame("StatusBar", nil, track)
    ui.gauge:SetPoint("TOPLEFT", 1, -1)
    ui.gauge:SetPoint("BOTTOMRIGHT", -1, 1)
    ui.gauge:SetStatusBarTexture(WHITE)
    ui.gauge:SetMinMaxValues(0, MAX_LEN)
    ui.gauge:SetValue(0)
    track:EnableMouse(true)
    W.Tooltip(track, L.GAUGE, L.GAUGE_TIP)
    ui.text = W.Text(f, "GameFontHighlightSmall")
    ui.text:SetPoint("TOPLEFT", CENTER_X, TEXT_Y - 14)
    ui.text:SetWidth(CENTER_W)
    ui.text:SetWordWrap(true)
    ui.text:SetTextColor(0.75, 0.9, 1)

    ui.status = W.Text(f, "GameFontHighlightSmall")
    ui.status:SetPoint("BOTTOMLEFT", CENTER_X, 18)
    ui.status:SetWidth(CENTER_W - 420)
    ui.status:SetWordWrap(false)

    ui.save = W.Button(f, L.SAVE, 110, 24)
    ui.save:SetPoint("BOTTOMRIGHT", f, "BOTTOMLEFT", CENTER_X + CENTER_W, 12)
    ui.save:SetScript("OnClick", MF.Save)
    ui.delete = W.Button(f, L.DELETE, 90, 24)
    ui.delete:SetPoint("RIGHT", ui.save, "LEFT", -6, 0)
    ui.delete:SetScript("OnClick", MF.Delete)
    ui.duplicate = W.Button(f, L.DUPLICATE, 90, 24)
    ui.duplicate:SetPoint("RIGHT", ui.delete, "LEFT", -6, 0)
    ui.duplicate:SetScript("OnClick", MF.Duplicate)
    W.Tooltip(ui.duplicate, L.DUPLICATE, L.DUPLICATE_HINT)
    ui.compress = W.Button(f, L.COMPRESS, 100, 24)
    ui.compress:SetPoint("RIGHT", ui.duplicate, "LEFT", -6, 0)
    ui.compress:SetScript("OnClick", function()
        if state.macro then state.macro.compact = true; MF.Refresh() end
    end)
end

local function createRight()
    local x = CENTER_X + CENTER_W + 14
    local w = FRAME_W - x - 12
    local scrollH = FRAME_H - 44
    local scroll = W.Scroll(f, w, scrollH)
    scroll:SetPoint("TOPLEFT", x, -32)
    local content = scroll.content
    local contentW = w - 26

    -- Sections (templates, commands, my templates) fold under their title.
    -- Folded sections are remembered in BetterMacroDB.panelFolded.
    local sections = {}
    local function folded()
        if not BetterMacroDB then return {} end
        BetterMacroDB.panelFolded = BetterMacroDB.panelFolded or {}
        return BetterMacroDB.panelFolded
    end
    local layout
    local function section(key, label)
        local s = { key = key, items = {} }
        local h = CreateFrame("Button", nil, content)
        h:SetSize(contentW, 18)
        h.arrow = h:CreateTexture(nil, "ARTWORK")
        h.arrow:SetSize(12, 12)
        h.arrow:SetPoint("LEFT", 0, 0)
        h.text = W.Text(h, "GameFontNormal", label)
        h.text:SetPoint("LEFT", h.arrow, "RIGHT", 4, 0)
        h:SetScript("OnEnter", function() h.text:SetTextColor(1, 1, 1) end)
        h:SetScript("OnLeave", function() h.text:SetTextColor(1, 0.82, 0) end)
        h:SetScript("OnClick", function()
            local fd = folded()
            fd[key] = not fd[key] or nil
            layout()
        end)
        s.header = h
        sections[#sections + 1] = s
        return s
    end
    -- item = { frame, height taken }
    local function add(s, frame, height) s.items[#s.items + 1] = { frame, height or 22 } end
    layout = function()
        local fd = folded()
        local y = -34 -- under the catalog button
        for _, s in ipairs(sections) do
            local closed = fd[s.key]
            s.header:ClearAllPoints()
            s.header:SetPoint("TOPLEFT", 0, y)
            s.header.arrow:SetTexture(closed and "Interface\\Buttons\\UI-PlusButton-Up" or "Interface\\Buttons\\UI-MinusButton-Up")
            y = y - 22
            for _, it in ipairs(s.items) do
                local frame, height = it[1], it[2]
                if closed then
                    frame:Hide()
                else
                    frame:ClearAllPoints()
                    frame:SetPoint("TOPLEFT", 0, y)
                    frame:Show()
                    y = y - height
                end
            end
            y = y - 10
        end
        content:SetHeight(math.max(scrollH, -y + 8))
    end

    -- Macro catalog: ready-made macros for your class, explained
    local catalog = W.Button(content, L.CATALOG, contentW, 24)
    catalog:SetPoint("TOPLEFT", 0, 0)
    catalog:SetScript("OnClick", function()
        if ns.CatalogFrame then ns.CatalogFrame.Toggle() else MF.Status(L.RESTART_CATALOG, 1, 0.75, 0.2) end
    end)
    W.Tooltip(catalog, L.CATALOG, L.CATALOG_TIP)

    local tplSection = section("templates", L.TEMPLATES)
    for i, t in ipairs(T.list) do
        local b = W.Flat(content)
        b:SetStyle("plain")
        b:SetLabel(L[t.key], false)
        b.label:ClearAllPoints()
        b.label:SetPoint("LEFT", 6, 0)
        b.label:SetPoint("RIGHT", -4, 0)
        b:SetSize(contentW, 20)
        b:SetScript("OnClick", function()
            if ns.locked then return end
            MF.New(T.Build(i))
        end)
        -- Preview: what the template would do for this character, without opening it
        W.Tooltip(b, function() return L[t.key], T.ExplainText(T.Build(i)) end)
        add(tplSection, b)
    end

    local cmdSection = section("commands", L.BLOCKS)
    local blocks = {
        { L.K_CAST, function() return U.NewCastLine("cast") end },
        { L.K_USE, function() return U.NewCastLine("use") end },
        { L.K_EQUIP, function() return U.NewCastLine("equip") end },
        { L.K_EQUIPSET, function() return U.NewCastLine("equipset") end },
        { L.K_SEQ, U.NewSequenceLine },
        { L.K_CASTRANDOM, function() local l = U.NewSequenceLine(); l.random = "cast"; return l end },
        { L.K_RAW, function() return U.NewRawLine("") end },
    }
    for _, c in ipairs(U.COMMANDS) do
        blocks[#blocks + 1] = { L["CMDNAME_" .. c], function() return U.NewCommandLine(c) end, true }
    end
    for _, def in ipairs(blocks) do
        local b = W.Flat(content)
        b:SetStyle(def[3] and "off" or "action")
        b:SetLabel(def[1], false)
        b.label:ClearAllPoints()
        b.label:SetPoint("LEFT", 6, 0)
        b:SetSize(contentW, 20)
        b:SetScript("OnClick", function() MF.AddLine(def[2]()) end)
        add(cmdSection, b)
    end

    local mySection = section("mytemplates", L.MY_TEMPLATES)
    local save = W.Button(content, L.SAVE_TEMPLATE, contentW, 22)
    save:SetScript("OnClick", saveTemplate)
    local rows = {}
    ui.refreshTemplates = function()
        for _, row in ipairs(rows) do row:Hide() end
        mySection.items = {}
        add(mySection, save, 26)
        local templates = S.Templates()
        for i, template in ipairs(templates) do
            local row = rows[i]
            if not row then
                row = W.Flat(content)
                row.label:ClearAllPoints()
                row.label:SetPoint("LEFT", 6, 0)
                row.label:SetPoint("RIGHT", -4, 0)
                W.Tooltip(row, function(self)
                    if not self.template then return end
                    return self.template.name, T.ExplainText(self.template) .. "\n\n|cff999999" .. L.TEMPLATE_ROW_TIP .. "|r"
                end)
                rows[i] = row
            end
            row.template = template
            row:SetStyle("plain")
            row:SetSize(contentW, 20)
            row:SetLabel(template.name, false)
            row:SetScript("OnClick", function(_, button)
                if ns.locked then return end
                if button == "RightButton" then
                    StaticPopup_Show("BETTERMACRO_TEMPLATE_DELETE", template.name, nil, i)
                else
                    MF.New(U.copy(template))
                end
            end)
            add(mySection, row)
        end
        layout() -- shows the rows unless the section is folded
    end
    ui.refreshTemplates()
end

StaticPopupDialogs["BETTERMACRO_TEMPLATE_REPLACE"] = {
    text = L.TEMPLATE_REPLACE, button1 = YES or "Yes", button2 = NO or "No",
    OnAccept = function()
        if ns.locked or not state.macro then return end
        S.SaveTemplate(state.macro); ui.refreshTemplates(); MF.Status(L.TEMPLATE_SAVED, 0.45, 1, 0.45)
    end,
    timeout = 0, whileDead = true, hideOnEscape = true, preferredIndex = 3,
}
StaticPopupDialogs["BETTERMACRO_TEMPLATE_DELETE"] = {
    text = L.TEMPLATE_DELETE, button1 = YES or "Yes", button2 = NO or "No",
    OnAccept = function(_, index)
        if ns.locked or not index then return end
        S.DeleteTemplate(index); ui.refreshTemplates()
    end,
    timeout = 0, whileDead = true, hideOnEscape = true, preferredIndex = 3,
}

local function createLockOverlay()
    -- In combat the game forbids saving macros: we keep the window readable,
    -- the live test running, and block edits on the list, blocks and palette.
    local zones = {
        { 8, -28, CENTER_X - 4, -(FRAME_H - 8) },                              -- macro list
        { CENTER_X - 2, HEADER_Y + 4, CENTER_X + CENTER_W + 2, TOOLBAR_Y - 26 }, -- header + blocks
        { CENTER_X + CENTER_W + 8, -28, FRAME_W - 8, -(FRAME_H - 8) },         -- palette
    }
    local frames = {}
    for i, z in ipairs(zones) do
        local lock = CreateFrame("Frame", nil, f, BACKDROP_TEMPLATE)
        lock:SetPoint("TOPLEFT", f, "TOPLEFT", z[1], z[2])
        lock:SetPoint("BOTTOMRIGHT", f, "TOPLEFT", z[3], z[4])
        lock:SetFrameLevel(f:GetFrameLevel() + 50)
        lock:EnableMouse(true)
        W.Backdrop(lock, { 0.25, 0.05, 0.05, 0.25 }, { 0.8, 0.3, 0.2, 0.6 })
        if i == 2 then
            local t = W.Text(lock, "GameFontNormalLarge", L.IN_COMBAT)
            t:SetPoint("CENTER")
        end
        lock:Hide()
        frames[i] = lock
    end
    ui.lock = { SetShown = function(_, v) for _, l in ipairs(frames) do l:SetShown(v) end end }
end

function MF.Create()
    if f then return end
    f = CreateFrame("Frame", "BetterMacroFrame", UIParent, BACKDROP_TEMPLATE)
    W.Backdrop(f, { 0.04, 0.04, 0.05, 0.97 }, { 0.4, 0.4, 0.45, 1 })
    f:SetSize(FRAME_W, FRAME_H)
    f:SetPoint("CENTER")
    f:SetFrameStrata("HIGH")
    f:SetClampedToScreen(true)
    f:SetMovable(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", f.StopMovingOrSizing)
    f:Hide()
    tinsert(UISpecialFrames, "BetterMacroFrame")

    local title = W.Text(f, "GameFontNormal", L.TITLE)
    title:SetPoint("TOP", 0, -8)
    local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", 2, 2)

    createLeft()
    createHeader()
    createCenter()
    createRight()
    createLockOverlay()

    local acc = 0
    f:SetScript("OnUpdate", function(_, elapsed)
        acc = acc + elapsed
        if acc >= 0.2 then acc = 0; tickLive() end
    end)
    keyButton("BetterMacroUndoKey", MF.Undo)
    keyButton("BetterMacroRedoKey", MF.Redo)
    f:SetScript("OnShow", syncBindings)
    f:SetScript("OnHide", function() W.CloseMenu(); closePopups(); ns.ShareFrame.Hide(); syncBindings() end)
    MF.SetLocked(InCombatLockdown and InCombatLockdown() or false)
end

function MF.Open(index)
    MF.Create()
    f:Show()
    if index then
        MF.Select(index)
    elseif not state.macro then
        MF.New()
    else
        MF.Refresh()
        MF.RefreshList()
    end
end

function MF.Toggle()
    if f and f:IsShown() then f:Hide() else MF.Open() end
end

function MF.IsShown()
    return f and f:IsShown()
end
