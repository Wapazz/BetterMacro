local _, ns = ...
local U, L = ns.U, ns.L

local E = {}
ns.Explainer = E

-- Long (explanations) or short (block buttons) name of a unit.
-- raid1-40 and partypet1-4 have no key of their own.
function E.UnitName(unit, short)
    local prefix = short and "UNITSHORT_" or "UNIT_"
    unit = unit or "target"
    local n = unit:match("^raid(%d+)$")
    if n then return L[prefix .. "RAID"]:format(tonumber(n)) end
    n = unit:match("^partypet(%d)$")
    if n then return L[prefix .. "PARTYPET"]:format(tonumber(n)) end
    return L[prefix .. unit]
end

local function unitName(unit) return E.UnitName(unit) end

-- "Battle Stance" for form 1 of the character playing, nil when unknown.
local function formName(n)
    local D = ns.Data
    return D and D.FormName and D.FormName(n) or nil
end

local function actionName(a, opts)
    if a and a.kind == "hole" then return L["ROLE_" .. tostring(a.role)] end
    if a and a.kind == "bag" then return L.BAG_SLOT:format(a.bag or 0, a.slot or 0) end
    if not a or not a.name or a.name == "" then
        if a and a.kind == "slot" and a.id then return tostring(a.id) end
        return L.MISSING_ACTION
    end
    if a.noToggle then return a.name .. L.NO_TOGGLE end
    return a.name
end

-- "If X or Y, <does the command>": a command line with conditions.
local function commandText(line, t)
    local conds = line.conds or {}
    if not ns.Generator.CommandConds(line) then return t end
    local before, catchAll = {}, false
    for _, b in ipairs(conds) do
        if U.HasConditions(b) then before[#before + 1] = E.CondPhrase(b) else catchAll = true; break end
    end
    if #before == 0 then return t end
    local lowered = t:gsub("^%u", string.lower)
    if catchAll then
        return t .. L.CMD_PREFER:format(U.joinAnd(before, L.OR))
    end
    return U.cap(L.IF:format(U.joinAnd(before, L.OR)) .. lowered)
end

-- "you hold Shift and the unit under your mouse is a living enemy"
function E.CondPhrase(b)
    local p = {}
    if b.mod then
        local keys, sep = U.ModList(b.mod)
        local names = {}
        for i, k in ipairs(keys) do names[i] = L["MOD_" .. k] end
        p[#p + 1] = L.C_HOLD:format(U.joinAnd(names, sep == "/" and L.OR or L.AND))
    end
    if b.exists == false then
        p[#p + 1] = L.C_NOEXISTS:format(unitName(b.unit))
    elseif b.rel or b.life or (b.unit and not U.IsSelfUnit(b.unit)) or b.exists then
        local u = unitName(b.unit)
        local f
        if b.rel == "harm" then
            f = (b.life == "alive" and L.C_ENEMY_ALIVE) or (b.life == "dead" and L.C_ENEMY_DEAD) or L.C_ENEMY
        elseif b.rel == "help" then
            f = (b.life == "alive" and L.C_FRIEND_ALIVE) or (b.life == "dead" and L.C_FRIEND_DEAD) or L.C_FRIEND
        else
            f = (b.life == "alive" and L.C_ALIVE) or (b.life == "dead" and L.C_DEAD) or L.C_EXISTS
        end
        p[#p + 1] = f:format(u)
    end
    if b.combat == true then p[#p + 1] = L.C_COMBAT elseif b.combat == false then p[#p + 1] = L.C_NOCOMBAT end
    if b.stealth == true then p[#p + 1] = L.C_STEALTH elseif b.stealth == false then p[#p + 1] = L.C_NOSTEALTH end
    if b.form ~= nil then
        local name = formName(b.form)
        p[#p + 1] = (b.form == 0 and L.C_NOFORM) or (name and L.C_FORM_NAMED:format(name)) or L.C_FORM:format(b.form)
    end
    if b.noform ~= nil then
        local name = formName(b.noform)
        p[#p + 1] = name and L.C_NOT_FORM_NAMED:format(name) or L.C_NOT_FORM:format(b.noform)
    end
    if b.nomod == true then p[#p + 1] = L.C_NOMOD
    elseif b.nomod then p[#p + 1] = L.C_NOMOD_KEY:format(L["MOD_" .. b.nomod]) end
    if b.swim == true then p[#p + 1] = L.C_SWIM elseif b.swim == false then p[#p + 1] = L.C_NOSWIM end
    if b.outdoors == true then p[#p + 1] = L.C_OUTDOORS elseif b.outdoors == false then p[#p + 1] = L.C_INDOORS end
    if b.pet == true then p[#p + 1] = L.C_PET
    elseif b.pet == false then p[#p + 1] = L.C_NOPET
    elseif b.pet then p[#p + 1] = L.C_PET_NAME:format(b.pet) end
    if b.button then p[#p + 1] = L.C_BUTTON:format(L["BUTTON_" .. b.button] or tostring(b.button)) end
    if b.channel == true then p[#p + 1] = L.C_CHANNEL elseif b.channel == false then p[#p + 1] = L.C_NOCHANNEL end
    if b.mounted == true then p[#p + 1] = L.C_MOUNTED elseif b.mounted == false then p[#p + 1] = L.C_NOMOUNTED end
    if b.group == true then p[#p + 1] = L.C_GROUP
    elseif b.group == false then p[#p + 1] = L.C_NOGROUP
    elseif b.group then p[#p + 1] = L["C_GROUP_" .. b.group] end
    if b.equipped then p[#p + 1] = L.C_EQUIPPED:format(b.equipped) end
    if b.noequipped then p[#p + 1] = L.C_NOEQUIPPED:format(b.noequipped) end
    return U.joinAnd(p, L.AND)
end

local function actionPhrase(cmd, b, opts)
    local a = b.action
    if a and a.kind == "slot" then
        local slot = L.SLOT_FALLBACK:format(a.id or 0)
        local nm = opts.slotName and opts.slotName(a.id)
        return L.A_SLOT:format(nm and (nm .. ", " .. slot) or slot)
    end
    local name = actionName(a, opts)
    -- The unit was already named in the condition: "... cast X on it"
    local named = b.unit and not U.IsSelfUnit(b.unit)
    if cmd == "equip" then return L.A_EQUIP:format(name) end
    if cmd == "equipset" then return L.A_EQUIPSET:format(name) end
    if cmd == "use" then
        if not b.unit then return L.A_USE:format(name) end
        return named and L.A_USE_IT:format(name) or L.A_USE_ON:format(name, unitName(b.unit))
    end
    return named and L.A_CAST_IT:format(name) or L.A_CAST_ON:format(name, unitName(b.unit))
end

local function explainCast(line, li, opts, items, warnings)
    local br = line.branches or {}
    local catchAt
    local missing = false
    for j, b in ipairs(br) do
        local cond = U.HasConditions(b) and E.CondPhrase(b) or ""
        local prefix
        if j == 1 then
            prefix = (cond ~= "") and L.IF:format(cond) or ""
        else
            prefix = (cond ~= "") and L.OTHERWISE_IF:format(cond) or L.OTHERWISE
        end
        local text = U.cap(prefix .. actionPhrase(line.cmd, b, opts))
        local unreachable = catchAt ~= nil
        if unreachable then text = text .. L.UNREACHABLE end
        items[#items + 1] = { kind = "branch", line = li, branch = j, text = text .. ".", unreachable = unreachable }

        -- Holes have their own warning (W_HOLES), they are not "nothing chosen"
        if not b.action or (b.action.kind ~= "slot" and b.action.kind ~= "hole" and (b.action.name or "") == "") then
            missing = true
        end
        if not catchAt and U.IsCatchAll(b) then catchAt = j end

        local isSpell = b.action and b.action.kind == "spell"
        if b.unit and not U.IsSelfUnit(b.unit) and not unreachable then
            if not b.rel and isSpell then warnings[#warnings + 1] = L.W_NO_REL:format(li, j, unitName(b.unit)) end
            if not b.life then warnings[#warnings + 1] = L.W_NO_LIFE:format(li, j, unitName(b.unit)) end
        end
        local nature = isSpell and opts.nature and opts.nature(b.action)
        if nature == "help" and b.rel == "harm" then
            warnings[#warnings + 1] = L.W_HELP_ON_ENEMY:format(li, j, b.action.name)
        elseif nature == "harm" and b.rel == "help" then
            warnings[#warnings + 1] = L.W_HARM_ON_ALLY:format(li, j, b.action.name)
        end
    end
    if missing then warnings[#warnings + 1] = L.W_NO_ACTION:format(li) end
    if catchAt and catchAt < #br then warnings[#warnings + 1] = L.W_UNREACHABLE:format(li, catchAt) end

    if not catchAt then
        items[#items + 1] = { kind = "note", line = li, text = L.NOTHING }
    else
        local last = br[catchAt]
        if not last.unit and line.cmd == "cast" and last.action and last.action.kind == "spell" then
            local nature = opts.nature and opts.nature(last.action)
            items[#items + 1] = { kind = "note", line = li, text = (nature == "help") and L.NOTARGET_HELP or L.NOTARGET_HARM }
        end
    end
end

local function explainSequence(line, li, opts, items, warnings)
    local names = {}
    for i, a in ipairs(line.steps or {}) do names[i] = actionName(a, opts) end
    if #names == 0 then
        warnings[#warnings + 1] = L.W_NO_ACTION:format(li)
        names[1] = L.MISSING_ACTION
    end
    local b = line.branch or {}
    local text = line.random and L.RANDOM:format(U.joinAnd(names, L.OR))
        or L.SEQ:format(table.concat(names, L.SEQ_THEN))
    if U.HasConditions(b) then
        text = L.IF:format(E.CondPhrase(b)) .. text:gsub("^%u", string.lower)
        items[#items + 1] = { kind = "branch", line = li, branch = 1, text = U.cap(text) }
        items[#items + 1] = { kind = "note", line = li, text = L.NOTHING }
    else
        items[#items + 1] = { kind = "branch", line = li, branch = 1, text = text }
    end
    if line.random then return end
    local r = line.reset or {}
    local why = {}
    if r.seconds and r.seconds > 0 then why[#why + 1] = L.RESET_SECONDS:format(r.seconds) end
    if r.target then why[#why + 1] = L.RESET_TARGET end
    if r.combat then why[#why + 1] = L.RESET_COMBAT end
    for _, m in ipairs(U.MODS) do if r[m] then why[#why + 1] = L.RESET_MOD:format(L["MOD_" .. m]) end end
    items[#items + 1] = { kind = "note", line = li,
        text = (#why > 0) and L.SEQ_RESET:format(U.joinAnd(why, L.OR)) or L.SEQ_RESET_NONE }
end

-- Returns items (sentences, in order) and warnings.
-- opts.nature(action) -> "help"|"harm"|nil ; opts.slotName(id) -> string ; opts.text = generated text
function E.Explain(macro, opts)
    opts = opts or {}
    local items, warnings = {}, {}
    local lines = macro.lines or {}
    if #lines == 0 then
        warnings[1] = L.W_EMPTY
        return items, warnings
    end
    local function shown(a)
        if a and a.kind == "slot" then
            return (opts.slotName and opts.slotName(a.id)) or L.SLOT_FALLBACK:format(a.id or 0)
        end
        return actionName(a, opts)
    end
    if macro.showtooltip and macro.tooltipBranches then
        -- "Taunt if you hold Shift, Shield Bash if you hold Ctrl, otherwise Defensive Stance"
        local parts, missing, catchAt = {}, false, nil
        local br = macro.tooltipBranches
        for j, b in ipairs(br) do
            local name = shown(b.action)
            if U.HasConditions(b) then
                parts[#parts + 1] = L.TT_PART_IF:format(name, E.CondPhrase(b))
            else
                parts[#parts + 1] = (j == 1) and name or L.TT_PART_ELSE:format(name)
                catchAt = j
            end
            if not b.action or (b.action.kind ~= "slot" and b.action.kind ~= "hole" and (b.action.name or "") == "") then
                missing = true
            end
            if catchAt then break end
        end
        items[#items + 1] = { kind = "note", text = L.SHOWTOOLTIP_COND:format(table.concat(parts, ", ")) }
        if not catchAt then items[#items + 1] = { kind = "note", text = L.TT_NO_FALLBACK } end
        if missing then warnings[#warnings + 1] = L.W_TT_NO_ACTION end
        if catchAt and catchAt < #br then warnings[#warnings + 1] = L.W_TT_UNREACHABLE:format(catchAt) end
    elseif macro.showtooltip and macro.tooltipRaw then
        items[#items + 1] = { kind = "note", text = L.SHOWTOOLTIP_RAW:format(macro.tooltipRaw) }
    elseif macro.showtooltip then
        local a = macro.tooltipAction
        items[#items + 1] = { kind = "note", text = a and L.SHOWTOOLTIP_FIXED:format(shown(a)) or L.SHOWTOOLTIP }
    end

    local casts = 0
    for li, line in ipairs(lines) do
        if #lines > 1 then items[#items + 1] = { kind = "header", line = li, text = L.LINE_HEADER:format(li) } end
        if line.kind == "cast" then
            if line.cmd == "cast" then casts = casts + 1 end
            explainCast(line, li, opts, items, warnings)
        elseif line.kind == "sequence" then
            casts = casts + 1
            explainSequence(line, li, opts, items, warnings)
        elseif line.kind == "command" and U.UNIT_COMMANDS[line.cmd] then
            -- /target, /focus, /assist act on the unit of the condition that matches
            local frag = L["A_" .. line.cmd:upper()]
            local conds = line.conds
            if not conds or #conds == 0 then conds = { {} } end
            local catchAll = false
            for j, b in ipairs(conds) do
                local cond = U.HasConditions(b) and E.CondPhrase(b) or ""
                local prefix
                if j == 1 then prefix = (cond ~= "") and L.IF:format(cond) or ""
                else prefix = (cond ~= "") and L.OTHERWISE_IF:format(cond) or L.OTHERWISE end
                items[#items + 1] = { kind = "branch", line = li, branch = j,
                    text = U.cap(prefix .. frag:format(unitName(b.unit))) .. "." }
                if U.IsCatchAll(b) then catchAll = true; break end
            end
            if not catchAll then items[#items + 1] = { kind = "note", line = li, text = L.NOTHING } end
        elseif line.kind == "command" then
            local t
            if line.cmd == "cancelaura" then
                t = L.CMD_cancelaura:format(actionName(line.action, opts))
            else
                t = L["CMD_" .. line.cmd]
            end
            items[#items + 1] = { kind = "branch", line = li, text = commandText(line, t) }
        else
            items[#items + 1] = { kind = "branch", line = li, text = L.RAW:format(line.text or "") }
        end
    end
    if U.HasHoles(macro) then table.insert(warnings, 1, L.W_HOLES) end
    if casts > 1 then warnings[#warnings + 1] = L.W_MULTI_CAST end
    if opts.text and #opts.text > 255 then warnings[#warnings + 1] = L.W_TOO_LONG:format(#opts.text) end
    if opts.checkName and U.trim(macro.name) == "" then warnings[#warnings + 1] = L.W_NO_NAME end
    return items, warnings
end
