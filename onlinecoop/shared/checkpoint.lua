-- Floor-start checkpoint save & resume for Local and Online Co-op.
-- Saved on the authoritative host right after floor-transition card selection,
-- before new_level() builds the new floor. Resuming restores to the exact start
-- of that floor so disconnects never lose a multi-floor run.

local ckpt_cache_variant = nil
local ckpt_cache_loaded = false
local ckpt_cache_data = nil

local function ckpt_variant()
    if mode and (mode.coop_variant == "endless" or mode.coop_variant == "charnier") then
        return mode.coop_variant
    end
    return "throne"
end

local function ckpt_path(variant)
    return "lan/checkpoint-" .. (variant or ckpt_variant()) .. ".txt"
end

local function ckpt_lan_writable()
    return type(file) == "function" and (type(isfolder) ~= "function" or isfolder("lan"))
end

local function ckpt_is_client()
    return mode and mode.net and mode.net.role == "client" or false
end

local function ckpt_int(v, default)
    if type(v) ~= "number" then return default or 0 end
    return v - (v % 1)
end

local function ckpt_join(list, sep)
    local out = ""
    for i, v in ipairs(list) do
        out = out .. (i > 1 and sep or "") .. tostr(v)
    end
    return out
end

local function ckpt_split(text, sep)
    local out = {}
    if not text or text == "" then return out end
    local start = 1
    for i = 1, #text + 1 do
        if i > #text or sub(text, i, i) == sep then
            add(out, sub(text, start, i - 1))
            start = i + 1
        end
    end
    return out
end

function coop_checkpoint_invalidate()
    ckpt_cache_variant = nil
    ckpt_cache_loaded = false
    ckpt_cache_data = nil
end

function coop_checkpoint_serialize(data)
    if type(data) ~= "table" then return nil end
    local lines = {
        "COOP_CKPT_V1",
        "variant=" .. tostr(data.variant or "throne"),
        "floor=" .. tostr(ckpt_int(data.floor, 2)),
        "rank=" .. tostr(max(0, ckpt_int(data.rank, 0))),
        "weapon=" .. tostr(max(0, ckpt_int(data.weapon, 0))),
        "lvl_max=" .. tostr(max(0, ckpt_int(data.lvl_max, 0))),
        "knight_dead=" .. (data.knight_dead and "1" or "0"),
        "torn_theo=" .. (data.torn_theo and "1" or "0"),
        "boss_upgrade=" .. (data.boss_upgrade and "1" or "0"),
        "decay=" .. ckpt_join(data.decay or {}, ","),
        "burdens=" .. ckpt_join(data.burdens or {}, ","),
        "cards=" .. ckpt_join(data.cards or {}, "|"),
        "souls=" .. ckpt_join(data.souls or {}, ","),
        "stats=" .. ckpt_join(data.stats or {0, 0, 0, 0, 0, 0, 0}, ","),
    }
    return ckpt_join(lines, "\n") .. "\n"
end

function coop_checkpoint_parse(raw, expected_variant)
    if type(raw) ~= "string" or #raw < 12 or #raw > 16384 then return nil end
    local fields = {}
    local first_line = nil
    local start = 1
    while start <= #raw do
        local stop = start
        while stop <= #raw and sub(raw, stop, stop) ~= "\n" do stop = stop + 1 end
        local line = sub(raw, start, stop - 1)
        if #line > 0 and sub(line, #line, #line) == "\r" then
            line = sub(line, 1, #line - 1)
        end
        if not first_line then
            first_line = line
            if first_line ~= "COOP_CKPT_V1" then return nil end
        elseif #line > 0 then
            local k, v = match(line, "^([a-z_]+)=(.*)$")
            if k then fields[k] = v end
        end
        start = stop + 1
    end
    local variant = fields.variant
    if variant ~= "throne" and variant ~= "endless" and variant ~= "charnier" then return nil end
    if expected_variant and variant ~= expected_variant then return nil end
    local floor = tonum(fields.floor)
    local rank = tonum(fields.rank)
    local weapon = tonum(fields.weapon)
    local lvl_max = tonum(fields.lvl_max) or 0
    if not floor or not rank or not weapon then return nil end
    local min_floor = variant == "charnier" and 1 or 2
    if floor < min_floor or floor > 999 or rank < 0 or rank > 99 or weapon < 0 or weapon > 99 then
        return nil
    end
    if variant == "throne" and floor > 12 then return nil end

    local cards = {}
    if fields.cards and fields.cards ~= "" then
        for _, cid in ipairs(ckpt_split(fields.cards, "|")) do
            if #cid > 0 and #cid <= 80 and not find(cid, "[\r\n|]") then
                add(cards, cid)
            end
        end
        if #cards > 64 then return nil end
    end

    local souls = {}
    if fields.souls and fields.souls ~= "" then
        for _, sid in ipairs(ckpt_split(fields.souls, ",")) do
            local n = tonum(sid)
            if not n or n < 0 or n > 64 then return nil end
            add(souls, ckpt_int(n, 0))
        end
        if #souls > 12 then return nil end
    end

    local decay = {}
    if fields.decay and fields.decay ~= "" then
        for _, item in ipairs(ckpt_split(fields.decay, ",")) do
            if item == "B" then
                add(decay, "B")
            else
                local n = tonum(item)
                if not n or n < 0 or n > 64 then return nil end
                add(decay, tostr(ckpt_int(n, 0)))
            end
        end
        if #decay > 200 then return nil end
    end

    local burdens = {}
    if fields.burdens and fields.burdens ~= "" then
        for _, item in ipairs(ckpt_split(fields.burdens, ",")) do
            local n = tonum(item)
            if not n or n < 0 or n > 64 then return nil end
            add(burdens, ckpt_int(n, 0))
        end
        if #burdens > 32 then return nil end
    end

    local stats = {0, 0, 0, 0, 0, 0, 0}
    if fields.stats and fields.stats ~= "" then
        local parts = ckpt_split(fields.stats, ",")
        if #parts == 7 then
            for i = 1, 7 do
                local n = tonum(parts[i])
                if n and n >= 0 then stats[i] = ckpt_int(n, 0) end
            end
        end
    end

    return {
        variant = variant,
        floor = ckpt_int(floor, min_floor),
        rank = ckpt_int(rank, 0),
        weapon = ckpt_int(weapon, 0),
        lvl_max = ckpt_int(lvl_max, 0),
        knight_dead = fields.knight_dead == "1",
        torn_theo = fields.torn_theo == "1",
        boss_upgrade = fields.boss_upgrade == "1",
        decay = decay,
        burdens = burdens,
        cards = cards,
        souls = souls,
        stats = stats,
    }
end

function coop_checkpoint_peek()
    if ckpt_is_client() then return nil end
    local variant = ckpt_variant()
    if ckpt_cache_loaded and ckpt_cache_variant == variant then
        return ckpt_cache_data
    end
    ckpt_cache_variant = variant
    ckpt_cache_loaded = true
    ckpt_cache_data = nil
    if type(file) ~= "function" then return nil end
    local path = ckpt_path(variant)
    if type(isfile) == "function" and not isfile(path) then return nil end
    local raw = file(path)
    ckpt_cache_data = coop_checkpoint_parse(raw, variant)
    return ckpt_cache_data
end

function coop_checkpoint_save()
    if not mode or mode.id ~= "coop" or ckpt_is_client() then return false end
    if not ckpt_lan_writable() then return false end
    local variant = ckpt_variant()
    local floor = ckpt_int(mode.lvl, 0)
    local min_floor = variant == "charnier" and 1 or 2
    if floor < min_floor then return false end

    local owned_cards = {}
    for _, sl in ipairs(card_slots or {}) do
        local ca = sl and sl.ca
        if ca and type(ca.id) == "string" and #ca.id > 0 and not find(ca.id, "[\r\n|]") then
            add(owned_cards, ca.id)
        end
    end

    local owned_souls = {}
    for _, sl in ipairs(souls or {}) do
        if type(sl) == "table" and type(sl.id) == "number" then
            add(owned_souls, ckpt_int(sl.id, 0))
        end
    end

    local torn_theo = false
    local boss_upgrade = false
    local decay = {}
    -- Inspect extra run upgrades beyond the initial base/weapon/rank/mode.upgrades entries.
    local initial_count = 1
        + (mode.weapons and 1 or 0)
        + (mode.ranks and 1 or 0)
        + (type(mode.upgrades) == "table" and #mode.upgrades or 0)
    for i, upg in ipairs(upgrades or {}) do
        if type(upg) == "table" then
            if upg.torn_theo then torn_theo = true end
            if type(upg.gain) == "table" and upg.gain[1] == 6
                and type(upg.sac) == "table" and upg.sac[1] == 5 then
                boss_upgrade = true
            elseif variant == "endless" and i > initial_count then
                if upg.blood_bowl == 1 then
                    add(decay, "B")
                elseif type(upg.gain) == "table" and type(upg.gain[1]) == "number" then
                    add(decay, tostr(ckpt_int(upg.gain[1], 0)))
                end
            end
        end
    end

    local burdens = {}
    if variant == "charnier" and type(SAVE) == "table"
        and type(SAVE.coop_charnier) == "table"
        and type(SAVE.coop_charnier.burdens) == "table" then
        for _, idx in ipairs(SAVE.coop_charnier.burdens) do
            if type(idx) == "number" then add(burdens, ckpt_int(idx, 0)) end
        end
    end

    local stats = {0, 0, 0, 0, 0, 0, 0}
    local st = mode.coop_stats
    if type(st) == "table" and type(st.players) == "table" then
        local p1, p2 = st.players[1] or {}, st.players[2] or {}
        stats = {
            ckpt_int(p1.damage, 0), ckpt_int(p1.kills, 0), ckpt_int(p1.souls, 0),
            ckpt_int(p2.damage, 0), ckpt_int(p2.kills, 0), ckpt_int(p2.souls, 0),
            ckpt_int(st.knight_deaths, 0),
        }
    end

    local data = {
        variant = variant,
        floor = floor,
        rank = ckpt_int(mode.ranks_index, 0),
        weapon = ckpt_int(mode.weapons_index, 0),
        lvl_max = ckpt_int(mode.lvl_max, 0),
        knight_dead = mode.knight_ever_died == true,
        torn_theo = torn_theo,
        boss_upgrade = boss_upgrade,
        decay = decay,
        burdens = burdens,
        cards = owned_cards,
        souls = owned_souls,
        stats = stats,
    }
    local text = coop_checkpoint_serialize(data)
    if not text then return false end
    file(ckpt_path(variant), text)
    ckpt_cache_variant = variant
    ckpt_cache_loaded = true
    ckpt_cache_data = data
    if _log then
        _log("[COOP CHECKPOINT] saved variant=" .. variant .. " floor=" .. floor
            .. " cards=" .. #owned_cards .. " souls=" .. #owned_souls
            .. " knight_dead=" .. (data.knight_dead and "1" or "0"))
    end
    return true
end

function coop_checkpoint_clear(variant)
    if ckpt_is_client() then return false end
    local v = variant or ckpt_variant()
    ckpt_cache_variant = v
    ckpt_cache_loaded = true
    ckpt_cache_data = nil
    if not ckpt_lan_writable() then return false end
    local path = ckpt_path(v)
    if type(isfile) == "function" and not isfile(path) then return false end
    file(path, "OFF")
    if _log then _log("[COOP CHECKPOINT] cleared variant=" .. v) end
    return true
end

-- Place restored cards into native slots without triggering 20 stacked landing
-- tweens/shakes, while keeping cards.pool counts faithful to normal drafts.
function coop_checkpoint_apply(ckpt)
    if type(ckpt) ~= "table" then return false end
    if type(upgrades) == "table" then
        if ckpt.torn_theo then add(upgrades, {torn_theo = true}) end
        if ckpt.boss_upgrade then add(upgrades, {gain = {6}, sac = {5}}) end
        for _, item in ipairs(ckpt.decay or {}) do
            if item == "B" then
                add(upgrades, {blood_bowl = 1})
            else
                local tp = tonum(item)
                if tp then add(upgrades, {gain = tp == 0 and {0, 0} or {tp}}) end
            end
        end
    end

    if type(new_card) == "function" and type(get_free_card_slot) == "function" then
        for _, cid in ipairs(ckpt.cards or {}) do
            local def = type(get_card) == "function" and get_card(cid) or nil
            if def then
                if type(cards) == "table" and type(cards.pool) == "table" then
                    for i, pool_card in ipairs(cards.pool) do
                        if pool_card and pool_card.id == cid then
                            pool_card.n = (pool_card.n or 1) - 1
                            if pool_card.n <= 0 then
                                if type(del) == "function" then del(cards.pool, pool_card)
                                else deli(cards.pool, i) end
                            end
                            break
                        end
                    end
                end
                local card = new_card(cid)
                local slot = card and get_free_card_slot(card)
                if slot then
                    slot.ca = card
                    card.sl = slot
                    card.x = slot.x
                    card.y = slot.y
                elseif card and type(kl) == "function" then
                    kl(card)
                end
            end
        end
    end

    if type(build_stack) == "function" then build_stack() end

    if type(add_soul) == "function" then
        for _, sid in ipairs(ckpt.souls or {}) do
            add_soul(sid)
        end
    end

    mode.knight_ever_died = ckpt.knight_dead == true
    local s = ckpt.stats or {0, 0, 0, 0, 0, 0, 0}
    mode.coop_stats = {
        running = true,
        players = {
            {damage = s[1] or 0, kills = s[2] or 0, souls = s[3] or 0},
            {damage = s[4] or 0, kills = s[5] or 0, souls = s[6] or 0},
        },
        knight_deaths = s[7] or 0,
    }
    if type(has_card) == "function" and has_card("Co-op Cheval de Frise") then
        mode.coop_barricades_pending = true
    end
    mode.lvl = ckpt.floor
    mode.turns = 0
    mode.ai_lvl = 0
    mode.coop_opening_king_turn = true
    mode.black_actions = 0
    mode.coop_auto_select_knight_pending = nil
    if _log then
        _log("[COOP CHECKPOINT] restored variant=" .. ckpt.variant .. " floor=" .. ckpt.floor
            .. " cards=" .. #(ckpt.cards or {}) .. " souls=" .. #(ckpt.souls or {})
            .. " knight_dead=" .. (mode.knight_ever_died and "1" or "0"))
    end
    return true
end

local function ckpt_menu_visible()
    if not mode or mode.id ~= "coop" or ckpt_is_client() then return false end
    if mode.coop_run_active or mode.coop_lobby_only or mode.coop_stats_screen
        or mode.coop_duel or mode.coop_pause_menu_open then
        return false
    end
    if mode.net and (mode.net.cg_active or mode.net.cg_returned) then return false end
    return coop_checkpoint_peek() ~= nil
end

local function ckpt_can_start()
    if not mode or not mode.net then return true end
    return mode.net.role == "host" and mode.net.peer_ok
        and onlinecoop_lan and onlinecoop_lan.status == "connected"
        and not mode.net.cg_active
end

local function ckpt_trigger_resume()
    local ckpt = coop_checkpoint_peek()
    if not ckpt or not ckpt_can_start() then return false end
    if type(btnclr) == "function" then btnclr() end
    menu = nil
    if type(remove_buts) == "function" then remove_buts() end
    if type(sfx) == "function" then sfx("menu_in", .7) end
    mode.coop_resume_checkpoint = ckpt
    start()
    return true
end

local function ckpt_bounds()
    local cw = 12
    local bw = 112
    local bh = 22
    local bx = MCW - bw - cw - 6
    local by = 4
    return bx, by, bw, bh, bx + bw + 2, by, cw, bh
end

function coop_checkpoint_install_ui()
    if type(defbtn) == "function" then
        defbtn("coop_resume_key", 0, "k:f8")
    end
    if type(prepend) == "function" then
        prepend("_update", function()
            if not ckpt_menu_visible() then return end
            if btnp("coop_resume_key", 0) and ckpt_can_start() then
                ckpt_trigger_resume()
                return
            end
            if not btnp("coop_mouse_probe", 0) then return end
            local mx = btnv("coop_mouse_x_probe", 0)
            local my = btnv("coop_mouse_y_probe", 0)
            local bx, by, bw, bh, cx, cy, cw, ch = ckpt_bounds()
            if mx >= cx and mx < cx + cw and my >= cy and my < cy + ch then
                btnclr()
                coop_checkpoint_clear()
                if type(sfx) == "function" then sfx("menu_out", .5) end
            elseif mx >= bx and mx < bx + bw and my >= by and my < by + bh then
                btnclr()
                if ckpt_can_start() then ckpt_trigger_resume() end
            end
        end, "coop_checkpoint_input")
    end
    if type(append) == "function" then
        append("_draw", function()
            if not ckpt_menu_visible() then return end
            local ckpt = coop_checkpoint_peek()
            if not ckpt then return end
            local zh = current_lang == "simplified_chinese"
            local ready = ckpt_can_start()
            local mx = btnv("coop_mouse_x_probe", 0) or -100
            local my = btnv("coop_mouse_y_probe", 0) or -100
            local bx, by, bw, bh, cx, cy, cw, ch = ckpt_bounds()
            local over_resume = ready and mx >= bx and mx < bx + bw and my >= by and my < by + bh
            local over_clear = mx >= cx and mx < cx + cw and my >= cy and my < cy + ch
            clip()
            pal()
            rectfill(bx, by, bx + bw - 1, by + bh - 1, over_resume and 3 or 1)
            rect(bx, by, bx + bw - 1, by + bh - 1, ready and (over_resume and 4 or 5) or 2)
            local floor_text
            if ckpt.variant == "charnier" then
                floor_text = (ckpt.floor + 1) .. "/" .. max(ckpt.floor + 1, ckpt.lvl_max + 1)
            else
                floor_text = tostr(ckpt.floor)
            end
            local title = zh and ("继续第 " .. floor_text .. " 层 (F8)") or ("Resume F" .. floor_text .. " (F8)")
            lprint(title, bx + bw / 2, by + 3, ready and 4 or 3, 1)
            local sub_text
            if not ready then
                sub_text = zh and "等待 2P 进入..." or "Waiting for 2P..."
            else
                local gun = weapons and weapons[ckpt.weapon + 1]
                local gun_name = gun and (lang[gun.name] or gun.name) or ""
                if #gun_name > 12 then gun_name = sub(gun_name, 1, 12) end
                if ckpt.variant == "throne" then
                    sub_text = gun_name .. " R" .. (ckpt.rank + 1)
                else
                    sub_text = gun_name .. (zh and ("  卡" .. #(ckpt.cards or {})) or ("  " .. #(ckpt.cards or {}) .. "c"))
                end
            end
            lprint(sub_text, bx + bw / 2, by + 13, 3, 1)
            rectfill(cx, cy, cx + cw - 1, cy + ch - 1, over_clear and 5 or 1)
            rect(cx, cy, cx + cw - 1, cy + ch - 1, over_clear and 4 or 3)
            lprint("X", cx + cw / 2, cy + 7, 4, 1)
        end, "coop_checkpoint_draw")
    end
end
