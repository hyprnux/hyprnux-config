-- lib/zones: the pure geometry of the snap zones and the arrow transitions (no hl call). The
-- handler that uses it is tests/unit/test_snap.lua.
return function(T)
    local Z = assert(loadfile(T.base .. "/lib/zones.lua"))()

    local function box(x, y, w, h) return { x = x, y = y, w = w, h = h } end

    ------------------------------------------------------------------ the usable area
    T.test("zones.area: a bar reserved on the left, the four sides, the bottom, and none", function()
        -- eDP-1 of the default setup: 3840x2400 at scale 1.6 = 2400x1500, the bar 44 wide on the left.
        T.eq(Z.area({ x = 0, y = 0, w = 2400, h = 1500, reserved = { left = 44 } }), box(44, 0, 2356, 1500))
        T.eq(Z.area({ x = 0, y = 0, w = 2400, h = 1500, reserved = { left = 44, top = 8, right = 8, bottom = 8 } }),
            box(44, 8, 2348, 1484))
        -- a dock on the bottom of a monitor that does not start at the origin
        T.eq(Z.area({ x = 100, y = 50, w = 1920, h = 1080, reserved = { bottom = 48 } }), box(100, 50, 1920, 1032))
        T.eq(Z.area({ x = 0, y = 0, w = 1920, h = 1080, reserved = {} }), box(0, 0, 1920, 1080), "an empty list")
        T.eq(Z.area({ x = -1920, y = 0, w = 1920, h = 1080 }), box(-1920, 0, 1920, 1080), "no field, a monitor on the left")
    end)

    T.test("zones.area: whole pixels, and never an empty area", function()
        local a = Z.area({ x = 0, y = 0, w = 2400.0, h = 1500.5, reserved = { left = 44.0 } })
        T.eq(math.type(a.x), "integer")
        T.eq(math.type(a.w), "integer")
        T.eq(a, box(44, 0, 2356, 1500))
        T.eq(Z.area({ x = 0, y = 0, w = 10, h = 10, reserved = { left = 20, bottom = 30 } }), box(20, 0, 1, 1))
    end)

    ------------------------------------------------------------------ the rectangles
    T.test("zones.rect: the left and right halves with gaps of 64 and of 0", function()
        local area = Z.area({ x = 0, y = 0, w = 2400, h = 1500, reserved = { left = 44 } })
        -- gaps_out 64 on every side, gaps_in 64 on each side of a window = 128 between two zones.
        local wide = { left = 64, top = 64, right = 64, bottom = 64, inner_x = 128, inner_y = 128 }
        T.eq(Z.rect("left", area, wide), box(108, 64, 1050, 1372))
        T.eq(Z.rect("right", area, wide), box(1286, 64, 1050, 1372))
        local none = { left = 0, top = 0, right = 0, bottom = 0, inner_x = 0, inner_y = 0 }
        T.eq(Z.rect("left", area, none), box(44, 0, 1178, 1500))
        T.eq(Z.rect("right", area, none), box(1222, 0, 1178, 1500))
    end)

    T.test("zones.rect: every zone, with the gaps of the default config", function()
        -- gaps_out 5 on every side, gaps_in 4 on each side of a window = 8 between two zones.
        local area = Z.area({ x = 0, y = 0, w = 2400, h = 1500, reserved = { left = 44 } })
        local gaps = { left = 5, top = 5, right = 5, bottom = 5, inner_x = 8, inner_y = 8 }
        T.eq(Z.rect("left", area, gaps), box(49, 5, 1169, 1490))
        T.eq(Z.rect("right", area, gaps), box(1226, 5, 1169, 1490))
        T.eq(Z.rect("top_left", area, gaps), box(49, 5, 1169, 741))
        T.eq(Z.rect("top_right", area, gaps), box(1226, 5, 1169, 741))
        T.eq(Z.rect("bottom_left", area, gaps), box(49, 754, 1169, 741))
        T.eq(Z.rect("bottom_right", area, gaps), box(1226, 754, 1169, 741))
        T.eq(Z.rect("max", area, gaps), box(49, 5, 2346, 1490))
        T.eq(Z.rect("nowhere", area, gaps), nil)
    end)

    T.test("zones.rect: the halves and quarters fill the area and keep the gap between them", function()
        local area = box(44, 0, 2356, 1500)
        local gaps = { left = 5, top = 5, right = 5, bottom = 5, inner_x = 8, inner_y = 8 }
        local r = Z.rects(area, gaps)
        T.eq(r.left.x + r.left.w + 8, r.right.x, "the gap between the halves")
        T.eq(r.right.x + r.right.w, area.x + area.w - 5, "the right edge keeps gaps_out")
        T.eq(r.top_left.y + r.top_left.h + 8, r.bottom_left.y, "the gap between the quarters")
        T.eq(r.bottom_left.y + r.bottom_left.h, area.y + area.h - 5, "the bottom edge keeps gaps_out")
        T.eq(r.left.h, r.max.h)
        T.eq(r.top_left.w, r.left.w)
    end)

    T.test("zones.rect: an odd size loses no pixel, the right and bottom zones take the extra one", function()
        local area = box(0, 0, 101, 75)
        T.eq(Z.rect("left", area), box(0, 0, 50, 75))
        T.eq(Z.rect("right", area), box(50, 0, 51, 75))
        T.eq(Z.rect("top_right", area), box(50, 0, 51, 37))
        T.eq(Z.rect("bottom_left", area), box(0, 37, 50, 38))
        -- with a gap of 3 between the zones: 101 - 3 = 98, 49 each
        local gaps = { inner_x = 3, inner_y = 2 }
        T.eq(Z.rect("right", area, gaps), box(52, 0, 49, 75))
        T.eq(Z.rect("bottom_left", area, gaps), box(0, 38, 49, 37))
        for _, zone in ipairs(Z.ZONES) do
            local r = Z.rect(zone, area, gaps)
            T.eq(math.type(r.x) .. math.type(r.y) .. math.type(r.w) .. math.type(r.h), "integerintegerintegerinteger", zone)
        end
    end)

    T.test("zones.rect: unequal margins on the four sides", function()
        local area = Z.area({ x = 100, y = 50, w = 1000, h = 500 })
        local gaps = { left = 10, top = 2, right = 4, bottom = 6 }
        T.eq(Z.rect("max", area, gaps), box(110, 52, 986, 492))
        T.eq(Z.rect("left", area, gaps).x, 110)
        local right = Z.rect("right", area, gaps)
        T.eq(right.x + right.w, 110 + 986)
    end)

    T.test("zones.rect: a bar reserved on the bottom", function()
        local area = Z.area({ x = 0, y = 0, w = 1920, h = 1080, reserved = { bottom = 48 } })
        local gaps = { left = 5, top = 5, right = 5, bottom = 5, inner_x = 8, inner_y = 8 }
        T.eq(Z.rect("max", area, gaps), box(5, 5, 1910, 1022))
        T.eq(Z.rect("left", area, gaps), box(5, 5, 951, 1022))
        T.eq(Z.rect("right", area, gaps), box(964, 5, 951, 1022))
        T.eq(Z.rect("bottom_left", area, gaps), box(5, 520, 951, 507))
        T.eq(Z.rect("bottom_right", area, gaps), box(964, 520, 951, 507))
        T.eq(Z.rect("top_left", area, gaps), box(5, 5, 951, 507))
        -- nothing reaches into the bar: the lowest edge is 5 above the area's bottom
        T.eq(520 + 507, area.y + area.h - 5)
    end)

    T.test("zones.rect: no reserved area and no gap: the zones are the monitor's halves and quarters", function()
        local area = Z.area({ x = 0, y = 0, w = 1920, h = 1080 })
        T.eq(Z.rect("left", area), box(0, 0, 960, 1080))
        T.eq(Z.rect("right", area), box(960, 0, 960, 1080))
        T.eq(Z.rect("top_left", area), box(0, 0, 960, 540))
        T.eq(Z.rect("bottom_right", area), box(960, 540, 960, 540))
        T.eq(Z.rect("max", area), box(0, 0, 1920, 1080))
    end)

    T.test("zones.rects: one entry per zone, the same as rect", function()
        local area, gaps = box(10, 20, 800, 600), { left = 5, top = 5, right = 5, bottom = 5, inner_x = 8, inner_y = 8 }
        local all = Z.rects(area, gaps)
        for _, zone in ipairs(Z.ZONES) do T.eq(all[zone], Z.rect(zone, area, gaps), zone) end
        local n = 0
        for _ in pairs(all) do n = n + 1 end
        T.eq(n, 7)
    end)

    ------------------------------------------------------------------ which zone a window fills
    T.test("zones.detect: a window filling a zone within 2 pixels is in it", function()
        local area = box(44, 0, 2356, 1500)
        local gaps = { left = 5, top = 5, right = 5, bottom = 5, inner_x = 8, inner_y = 8 }
        local rects = Z.rects(area, gaps)
        for _, zone in ipairs(Z.ZONES) do
            local r = rects[zone]
            T.eq(Z.detect(box(r.x, r.y, r.w, r.h), rects), zone, zone)
            T.eq(Z.detect(box(r.x + 2, r.y - 2, r.w + 2, r.h - 2), rects), zone, zone .. " within the tolerance")
            T.eq(Z.detect(box(r.x + 3, r.y, r.w, r.h), rects), nil, zone .. " 3 pixels off")
        end
        T.eq(Z.detect(box(300, 300, 640, 480), rects), nil, "a free window")
        T.eq(Z.detect(box(49, 5, 1169, 1490), rects, 0), "left")
        T.eq(Z.detect(box(50, 5, 1169, 1490), rects, 0), nil, "no tolerance")
        T.eq(Z.detect(box(51.0, 5.5, 1169, 1490), rects), "left", "float numbers")
    end)

    ------------------------------------------------------------------ the middle of the area
    T.test("zones.fallback: three fifths of the area, centered", function()
        T.eq(Z.fallback(box(0, 0, 1000, 500)), box(200, 100, 600, 300))
        T.eq(Z.fallback(box(44, 0, 2356, 1500), { left = 5, top = 5, right = 5, bottom = 5 }),
            box(44 + 5 + 469, 5 + 298, 1407, 894))
        local f = Z.fallback(box(0, 0, 1001, 501))
        T.eq(math.type(f.x), "integer")
        T.eq(math.type(f.w), "integer")
    end)

    ------------------------------------------------------------------ the transitions
    -- The table of lib/zones.lua, one row per case: from, arrow, target ("-" = nil: nothing happens).
    local ROWS = {
        { "none", "left", "left" }, { "none", "right", "right" }, { "none", "up", "max" }, { "none", "down", "-" },
        { "left", "left", "-" }, { "left", "right", "free" }, { "left", "up", "top_left" }, { "left", "down", "bottom_left" },
        { "right", "left", "free" }, { "right", "right", "-" }, { "right", "up", "top_right" }, { "right", "down", "bottom_right" },
        { "top_left", "left", "-" }, { "top_left", "right", "top_right" }, { "top_left", "up", "-" }, { "top_left", "down", "left" },
        { "top_right", "left", "top_left" }, { "top_right", "right", "-" }, { "top_right", "up", "-" }, { "top_right", "down", "right" },
        { "bottom_left", "left", "-" }, { "bottom_left", "right", "bottom_right" }, { "bottom_left", "up", "left" }, { "bottom_left", "down", "-" },
        { "bottom_right", "left", "bottom_left" }, { "bottom_right", "right", "-" }, { "bottom_right", "up", "right" }, { "bottom_right", "down", "-" },
        { "max", "left", "left" }, { "max", "right", "right" }, { "max", "up", "-" }, { "max", "down", "free" },
    }

    T.test("zones.next: every row of the transition table", function()
        for _, row in ipairs(ROWS) do
            local from, arrow, want = row[1], row[2], row[3]
            T.eq(Z.next(from ~= "none" and from or nil, arrow), want ~= "-" and want or nil, from .. " + " .. arrow)
        end
    end)

    T.test("zones.next: the table covers every zone and every arrow once", function()
        local seen, count = {}, 0
        for _, row in ipairs(ROWS) do
            T.ok(not seen[row[1] .. row[2]], "twice: " .. row[1] .. " + " .. row[2])
            seen[row[1] .. row[2]] = true
            count = count + 1
        end
        T.eq(count, (#Z.ZONES + 1) * 4)
        for _, zone in ipairs(Z.ZONES) do
            for _, arrow in ipairs({ "left", "right", "up", "down" }) do T.ok(seen[zone .. arrow], zone .. " + " .. arrow) end
        end
    end)

    T.test("zones.next: the cases of the card", function()
        T.eq(Z.next(nil, "left"), "left")
        T.eq(Z.next("left", "up"), "top_left")
        T.eq(Z.next("left", "down"), "bottom_left")
        T.eq(Z.next("top_left", "down"), "left", "back to the half")
        T.eq(Z.next("left", "right"), Z.FREE, "back to the free geometry, not to the right half")
        T.eq(Z.next(nil, "up"), "max")
        T.eq(Z.next("max", "down"), Z.FREE)
        T.eq(Z.next(nil, "down"), nil, "nothing: hiding a window is another feature")
        T.eq(Z.FREE, "free")
    end)

    T.test("zones.next: an unknown arrow does nothing, an unknown zone counts as none", function()
        T.eq(Z.next("left", "diagonal"), nil)
        T.eq(Z.next(nil, nil), nil)
        T.eq(Z.next("elsewhere", "left"), "left")
        T.eq(Z.next("elsewhere", "up"), "max")
    end)
end
