-- KickTracker.lua
-- Tracks hostile interrupt cooldowns in PvP so you can fake cast safely.
-- Green timer = interrupt on CD (safe to cast). Red READY = they can kick you.

local VERSION = "1.0"

-- ============================================================
-- Interrupt spell database: spellId -> { name, cooldown (sec) }
-- ============================================================
local INTERRUPTS = {
    -- Rogue: Kick (ranks 1-5)
    [1766]  = { name = "Kick",         cd = 10 },
    [1767]  = { name = "Kick",         cd = 10 },
    [1768]  = { name = "Kick",         cd = 10 },
    [1769]  = { name = "Kick",         cd = 10 },
    [38768] = { name = "Kick",         cd = 10 },
    -- Warrior: Pummel (ranks 1-2)
    [6552]  = { name = "Pummel",       cd = 10 },
    [6554]  = { name = "Pummel",       cd = 10 },
    -- Warrior: Shield Bash (ranks 1-4)
    [72]    = { name = "Shield Bash",  cd = 12 },
    [1671]  = { name = "Shield Bash",  cd = 12 },
    [1672]  = { name = "Shield Bash",  cd = 12 },
    [29704] = { name = "Shield Bash",  cd = 12 },
    -- Mage: Counterspell
    [2139]  = { name = "Counterspell", cd = 30 },
    -- Shaman: Earth Shock (ranks 1-8)
    [8042]  = { name = "Earth Shock",  cd = 6  },
    [8044]  = { name = "Earth Shock",  cd = 6  },
    [8045]  = { name = "Earth Shock",  cd = 6  },
    [8046]  = { name = "Earth Shock",  cd = 6  },
    [10412] = { name = "Earth Shock",  cd = 6  },
    [10413] = { name = "Earth Shock",  cd = 6  },
    [10414] = { name = "Earth Shock",  cd = 6  },
    [25454] = { name = "Earth Shock",  cd = 6  },
    -- Warlock Felhunter: Spell Lock (ranks 1-2)
    [19244] = { name = "Spell Lock",   cd = 24 },
    [19647] = { name = "Spell Lock",   cd = 24 },
}

-- ============================================================
-- Class colors
-- ============================================================
local CLASS_COLORS = {
    WARRIOR  = { 0.78, 0.61, 0.43 },
    PALADIN  = { 0.96, 0.55, 0.73 },
    HUNTER   = { 0.67, 0.83, 0.45 },
    ROGUE    = { 1.00, 0.96, 0.41 },
    PRIEST   = { 1.00, 1.00, 1.00 },
    SHAMAN   = { 0.00, 0.44, 0.87 },
    MAGE     = { 0.41, 0.80, 0.94 },
    WARLOCK  = { 0.58, 0.51, 0.79 },
    DRUID    = { 1.00, 0.49, 0.04 },
}
local DEFAULT_COLOR = { 0.80, 0.80, 0.80 }

-- Returns classColor, englishClass for a given GUID
local function GetClassInfo(guid)
    if not guid then return DEFAULT_COLOR, nil end
    local _, englishClass = GetPlayerInfoByGUID(guid)
    if englishClass then
        return CLASS_COLORS[englishClass] or DEFAULT_COLOR, englishClass
    end
    return DEFAULT_COLOR, nil
end

-- ============================================================
-- State: tracked[playerName] = { spellName, readyAt, classColor, englishClass }
-- ============================================================
local tracked = {}

-- ============================================================
-- UI
-- ============================================================
local FRAME_W  = 220
local ROW_H    = 32
local ICON_S   = 24   -- portrait icon size
local ICON_PAD = 4    -- left padding for icon

local growUp = false

local main = CreateFrame("Frame", "KickTrackerFrame", UIParent)
main:SetSize(FRAME_W, ROW_H)
main:SetFrameStrata("MEDIUM")
main:SetMovable(true)
main:EnableMouse(true)
main:RegisterForDrag("LeftButton")

local function ApplyAnchor()
    local left   = main:GetLeft()
    local top    = main:GetTop()
    local bottom = main:GetBottom()
    main:ClearAllPoints()
    if growUp then
        main:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", left, bottom)
    else
        main:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", left, top)
    end
end

main:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 700, -300)
main:SetScript("OnDragStart", main.StartMoving)
main:SetScript("OnDragStop", function(self)
    self:StopMovingOrSizing()
    ApplyAnchor()
end)

-- Outer frame background
local bg = main:CreateTexture(nil, "BACKGROUND")
bg:SetAllPoints()
bg:SetColorTexture(0.05, 0.05, 0.05, 0.85)

-- Empty state text
local emptyText = main:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
emptyText:SetPoint("CENTER")
emptyText:SetTextColor(0.5, 0.5, 0.5)
emptyText:SetText("Watching for interrupts...")

-- ============================================================
-- Row pool
-- ============================================================
local rowPool = {}

local function GetRow(index)
    if not rowPool[index] then
        local row = CreateFrame("Frame", nil, main)
        row:SetSize(FRAME_W, ROW_H)

        -- Row card background
        row.bg = row:CreateTexture(nil, "BACKGROUND")
        row.bg:SetAllPoints()
        row.bg:SetColorTexture(0.13, 0.13, 0.13, 0.9)

        -- Bottom separator line
        row.sep = row:CreateTexture(nil, "BACKGROUND")
        row.sep:SetPoint("BOTTOMLEFT")
        row.sep:SetPoint("BOTTOMRIGHT")
        row.sep:SetHeight(1)
        row.sep:SetColorTexture(0.3, 0.3, 0.3, 0.6)

        -- Class portrait (UI-Classes-Circles is already circular)
        row.portrait = row:CreateTexture(nil, "ARTWORK")
        row.portrait:SetSize(ICON_S, ICON_S)
        row.portrait:SetPoint("LEFT", ICON_PAD, 0)
        row.portrait:SetTexture("Interface\\TargetingFrame\\UI-Classes-Circles")

        -- Name label
        row.nameFnt = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        row.nameFnt:SetPoint("LEFT", ICON_PAD + ICON_S + 6, 0)
        row.nameFnt:SetJustifyH("LEFT")
        row.nameFnt:SetWordWrap(false)

        -- Timer label
        row.timerFnt = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        row.timerFnt:SetPoint("RIGHT", -8, 0)
        row.timerFnt:SetWidth(50)
        row.timerFnt:SetJustifyH("RIGHT")

        rowPool[index] = row
    end
    return rowPool[index]
end

-- ============================================================
-- Display update (~10 Hz)
-- ============================================================
local function UpdateDisplay()
    local now = GetTime()

    local list = {}
    for name, data in pairs(tracked) do
        list[#list + 1] = { name = name, data = data }
    end
    table.sort(list, function(a, b) return a.name < b.name end)

    local count = #list

    for _, row in ipairs(rowPool) do
        row:Hide()
    end

    if count == 0 then
        emptyText:Show()
        main:SetHeight(ROW_H)
        return
    end

    emptyText:Hide()
    main:SetHeight(count * ROW_H)

    for i, entry in ipairs(list) do
        local row = GetRow(i)
        row:SetPoint("TOPLEFT", 0, -(i - 1) * ROW_H)
        row:Show()

        local remaining = entry.data.readyAt - now
        local cc = entry.data.classColor

        -- Portrait
        local coords = entry.data.englishClass and CLASS_ICON_TCOORDS and CLASS_ICON_TCOORDS[entry.data.englishClass]
        if coords then
            row.portrait:SetTexCoord(unpack(coords))
            row.portrait:Show()
        else
            row.portrait:Hide()
        end

        -- Name (class colored)
        row.nameFnt:SetText(entry.name)
        row.nameFnt:SetTextColor(cc[1], cc[2], cc[3])

        -- Timer
        if remaining > 0 then
            row.timerFnt:SetText(string.format("%.1fs", remaining))
            row.timerFnt:SetTextColor(0.3, 1.0, 0.3)
        else
            row.timerFnt:SetText("Ready")
            row.timerFnt:SetTextColor(1.0, 0.25, 0.25)
        end
    end
end

local throttle = 0
main:SetScript("OnUpdate", function(self, dt)
    throttle = throttle + dt
    if throttle >= 0.1 then
        throttle = 0
        UpdateDisplay()
    end
end)

-- ============================================================
-- Combat log event handling
-- ============================================================
local HOSTILE = 0x00000040

local eventFrame = CreateFrame("Frame")
eventFrame:RegisterEvent("COMBAT_LOG_EVENT_UNFILTERED")
eventFrame:RegisterEvent("PLAYER_REGEN_ENABLED")

eventFrame:SetScript("OnEvent", function(self, event)
    if event == "PLAYER_REGEN_ENABLED" then
        wipe(tracked)
        UpdateDisplay()
        return
    end

    local _, subevent, _, sourceGUID, sourceName, sourceFlags, _,
          destGUID, destName, _, _,
          spellId = CombatLogGetCurrentEventInfo()

    if subevent == "UNIT_DIED" then
        tracked[destName] = nil
        return
    end

    if subevent ~= "SPELL_INTERRUPT" and subevent ~= "SPELL_CAST_SUCCESS" then return end
    if bit.band(sourceFlags, HOSTILE) == 0 then return end

    local info = INTERRUPTS[spellId]
    if not info then return end

    local classColor, englishClass = GetClassInfo(sourceGUID)
    tracked[sourceName] = {
        spellName    = info.name,
        readyAt      = GetTime() + info.cd,
        classColor   = classColor,
        englishClass = englishClass,
    }
end)

-- ============================================================
-- Slash commands
-- ============================================================
SLASH_KICKTRACKER1 = "/kt"
SLASH_KICKTRACKER2 = "/kicktracker"
SlashCmdList["KICKTRACKER"] = function(msg)
    msg = (msg or ""):lower():match("^%s*(.-)%s*$")
    if msg == "hide" then
        main:Hide()
        print("|cff00ff00KickTracker:|r Hidden. /kt show to restore.")
    elseif msg == "show" then
        main:Show()
    elseif msg == "flip" then
        growUp = not growUp
        ApplyAnchor()
        print("|cff00ff00KickTracker:|r Growing " .. (growUp and "up" or "down") .. ".")
    elseif msg == "reset" or msg == "clear" then
        wipe(tracked)
        UpdateDisplay()
        print("|cff00ff00KickTracker:|r Cleared.")
    elseif msg == "test" then
        local now = GetTime()
        tracked["Roguemaster"]   = { spellName = "Kick",         readyAt = now + 7.4,  classColor = CLASS_COLORS.ROGUE,    englishClass = "ROGUE"   }
        tracked["Shadowstab"]    = { spellName = "Kick",         readyAt = now - 1,    classColor = CLASS_COLORS.ROGUE,    englishClass = "ROGUE"   }
        tracked["Frostbolticus"] = { spellName = "Counterspell", readyAt = now + 22.0, classColor = CLASS_COLORS.MAGE,     englishClass = "MAGE"    }
        tracked["Shamwow"]       = { spellName = "Earth Shock",  readyAt = now + 2.1,  classColor = CLASS_COLORS.SHAMAN,   englishClass = "SHAMAN"  }
        tracked["Pummelpete"]    = { spellName = "Pummel",       readyAt = now - 1,    classColor = CLASS_COLORS.WARRIOR,  englishClass = "WARRIOR" }
        main:Show()
        UpdateDisplay()
        print("|cff00ff00KickTracker:|r Test bars shown. /kt clear to remove.")
    else
        print("|cff00ff00KickTracker|r v" .. VERSION .. "  -  /kt show|hide|clear|test|flip")
        print("  Green = interrupt on CD (safe to cast)  |  Red = Ready (danger)")
        print("  Drag the frame to reposition.")
    end
end

print("|cff00ff00KickTracker|r v" .. VERSION .. " loaded. /kt for help.")
