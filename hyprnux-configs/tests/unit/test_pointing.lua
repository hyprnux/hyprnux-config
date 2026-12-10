-- lib/pointing.lua: the pointing devices of the machine from /proc, /sys and udev, and the names
-- Hyprland gives them. Every case reads a fake filesystem (path -> content); the machine of the
-- study (laptop with an I2C touchpad, a Bluetooth trackpad and three virtual pointers) is modelled
-- on the device layout of a real laptop; every name and identifier in it is synthetic.
return function(T)
    local P = dofile(T.base .. "/lib/pointing.lua")

    -- nodes: list of { name, event = N, minor = N, handlers = "kbd event3", udev = "ID_X=1\n..." | nil,
    -- nosys = true (no /sys file) }. Returns the reader and the file table.
    local function fake(nodes)
        local files, proc = {}, {}
        for _, n in ipairs(nodes) do
            local ev = n.event or 0
            proc[#proc + 1] = ("I: Bus=0003 Vendor=0000 Product=0000 Version=0000\nN: Name=\"%s\"\nP: Phys=\nS: Sysfs=/devices/virtual/input/input%d\nU: Uniq=\nH: Handlers=%s\nB: PROP=0\nB: EV=7\n"):format(n.name, ev, n.handlers or ("event" .. ev))
            if not n.nosys then files["/sys/class/input/event" .. ev .. "/dev"] = "13:" .. (n.minor or 64 + ev) .. "\n" end
            if n.udev then
                local lines = { "S:input/by-path/x", "I:1" }
                for l in n.udev:gmatch("[^\n]+") do lines[#lines + 1] = "E:" .. l end
                lines[#lines + 1] = "V:1"
                files["/run/udev/data/c13:" .. (n.minor or 64 + ev)] = table.concat(lines, "\n") .. "\n"
            end
        end
        files["/proc/bus/input/devices"] = table.concat(proc, "\n")
        return function(path) return files[path] end, files
    end

    local function scan(nodes)
        local read = fake(nodes)
        local devices, problems = P.scan(read)
        return devices, problems
    end
    local function by_event(devices, ev)
        for _, d in ipairs(devices) do if d.event == ev then return d end end
        error("no device " .. ev, 2)
    end

    -- The pointers of the study, with the udev data of the real machine (a /proc order that is not
    -- the event order, as on the machine).
    local MACHINE = {
        { name = "Lid Switch", event = 0, handlers = "event0" },
        { name = "AT Translated Set 2 keyboard", event = 3, handlers = "sysrq kbd leds event3", udev = "ID_INPUT=1\nID_INPUT_KEY=1\nID_INPUT_KEYBOARD=1\nID_BUS=i8042\n" },
        { name = "Video Bus", event = 5, handlers = "kbd event5", udev = "ID_INPUT=1\nID_INPUT_KEY=1\n" },
        { name = "Video Bus", event = 6, handlers = "kbd event6", udev = "ID_INPUT=1\nID_INPUT_KEY=1\n" },
        { name = "PS/2 Generic Mouse", event = 14, handlers = "event14 mouse2",
          udev = "ID_INPUT=1\nID_INPUT_MOUSE=1\nID_BUS=i8042\nID_SERIAL=noserial\nID_INTEGRATION=internal\nLIBINPUT_DEVICE_GROUP=11/2/1:isa0060/serio1\n" },
        { name = "FTSC1000:00 2808:3DC2", event = 4, handlers = "event4 mouse0",
          udev = "ID_INPUT=1\nID_INPUT_TOUCHSCREEN=1\nID_INPUT_WIDTH_MM=349\nID_INPUT_HEIGHT_MM=218\nID_BUS=i2c\nID_INTEGRATION=internal\nLIBINPUT_DEVICE_GROUP=18/2808/3dc2:i2c-FTSC1000:00\n" },
        { name = "VEN_06CB:00 06CB:CFF9 Mouse", event = 10, handlers = "event10 mouse1",
          udev = "ID_INPUT=1\nID_INPUT_POINTINGSTICK=0\nID_INPUT_MOUSE=1\nID_BUS=i2c\nID_SERIAL=noserial\nID_INTEGRATION=internal\nLIBINPUT_DEVICE_GROUP=18/6cb/cff9:i2c-VEN_06CB:00\n" },
        { name = "VEN_06CB:00 06CB:CFF9 Touchpad", event = 11, handlers = "event11 mouse3",
          udev = "ID_INPUT=1\nID_INPUT_TOUCHPAD=1\nID_INPUT_WIDTH_MM=148\nID_INPUT_HEIGHT_MM=86\nID_BUS=i2c\nID_SERIAL=noserial\nID_INTEGRATION=internal\nID_INPUT_TOUCHPAD_INTEGRATION=internal\nLIBINPUT_DEVICE_GROUP=18/6cb/cff9:i2c-VEN_06CB:00\n" },
        { name = "keyd virtual keyboard", event = 19, handlers = "sysrq kbd leds event19 rfkill", udev = "ID_INPUT=1\nID_INPUT_KEY=1\nID_INPUT_KEYBOARD=1\nID_SERIAL=noserial\n" },
        { name = "keyd virtual pointer", event = 20, handlers = "event20 mouse4 js0", udev = "ID_INPUT=1\nID_INPUT_MOUSE=1\nID_SERIAL=noserial\n" },
        -- Both a pointer and a keyboard: Hyprland makes two devices out of this node.
        { name = "ydotoold virtual device", event = 25, handlers = "sysrq kbd event25 mouse5 rfkill", udev = "ID_INPUT=1\nID_INPUT_MOUSE=1\nID_INPUT_KEY=1\nID_INPUT_KEYBOARD=1\nID_SERIAL=noserial\n" },
        { name = "Apple Inc. Magic Trackpad", event = 26, handlers = "event26 mouse6",
          udev = "ID_INPUT=1\nID_INPUT_TOUCHPAD=1\nID_INPUT_WIDTH_MM=161\nID_INPUT_HEIGHT_MM=115\nID_BUS=bluetooth\nID_INTEGRATION=external\nID_INPUT_TOUCHPAD_INTEGRATION=external\nLIBINPUT_DEVICE_GROUP=5/4c/265:00:00:5e:00:53:01\n" },
        { name = "Example Bluetooth Keyboard", event = 28, handlers = "sysrq kbd leds event28", udev = "ID_INPUT=1\nID_INPUT_KEY=1\nID_INPUT_KEYBOARD=1\nID_BUS=bluetooth\nID_INTEGRATION=external\n" },
    }

    T.test("hypr_name follows deviceNameToInternalString: space, newline, comma, ASCII lowercase", function()
        T.eq(P.hypr_name("VEN_06CB:00 06CB:CFF9 Touchpad"), "ven_06cb:00-06cb:cff9-touchpad")
        T.eq(P.hypr_name("Apple Inc. Magic Trackpad"), "apple-inc.-magic-trackpad")
        T.eq(P.hypr_name("PS/2 Generic Mouse"), "ps/2-generic-mouse")
        T.eq(P.hypr_name("a,b"), "a-b")
        T.eq(P.hypr_name("a\nb"), "a-b")
        T.eq(P.hypr_name("A  B"), "a--b", "every space, none merged")
        T.eq(P.hypr_name(""), "")
    end)

    T.test("hypr_name leaves dots, slashes, colons, tabs and non-ASCII bytes alone", function()
        T.eq(P.hypr_name("A.B/C:D\tE"), "a.b/c:d\te")
        T.eq(P.hypr_name("Clavier \195\137t\195\169"), "clavier-\195\137t\195\169", "UTF-8 bytes are not lowercased")
        T.eq(P.hypr_name("\200\201 X"), "\200\201-x")
        T.eq(P.hypr_name("Z[`{@"), "z[`{@", "no character next to the letters is touched")
    end)

    T.test("scan: the pointers of the machine, in /proc order, with Hyprland's names", function()
        local devices, problems = scan(MACHINE)
        T.eq(problems, {})
        local names, events = {}, {}
        for _, d in ipairs(devices) do names[#names + 1] = d.name; events[#events + 1] = d.event end
        T.eq(names, { "ps/2-generic-mouse", "ftsc1000:00-2808:3dc2", "ven_06cb:00-06cb:cff9-mouse", "ven_06cb:00-06cb:cff9-touchpad",
            "keyd-virtual-pointer", "ydotoold-virtual-device", "apple-inc.-magic-trackpad" })
        T.eq(events, { "event14", "event4", "event10", "event11", "event20", "event25", "event26" })
        T.eq(by_event(devices, "event11").kernel, "VEN_06CB:00 06CB:CFF9 Touchpad")
        T.eq(by_event(devices, "event14").kernel, "PS/2 Generic Mouse")
    end)

    T.test("scan: a node that is a pointer and a keyboard is two Hyprland devices (ydotoold-virtual-device and -1)", function()
        local devices = scan(MACHINE)
        local y = by_event(devices, "event25")
        T.eq(y.name, "ydotoold-virtual-device")
        T.eq(y.count, 2)
        T.ok(y.key and y.mouse)
        T.eq(P.is_unique(y), false)
        T.eq(P.block_names(y, devices), { "ydotoold-virtual-device", "ydotoold-virtual-device-1" }, "a mouse and a keyboard: the mouse blocks reach both")
    end)

    T.test("scan: flags, integration, bus, width, group of each pointer", function()
        local devices = scan(MACHINE)
        local tp = by_event(devices, "event11")
        T.eq({ tp.touchpad, tp.mouse, tp.pointingstick, tp.touchscreen, tp.tablet, tp.key }, { true, false, false, false, false, false })
        T.eq({ tp.integration, tp.bus, tp.width_mm, tp.group, tp.external_mouse, tp.count },
            { "internal", "i2c", 148, "18/6cb/cff9:i2c-VEN_06CB:00", false, 1 })
        local m = by_event(devices, "event10")   -- ID_INPUT_POINTINGSTICK=0 is false
        T.eq({ m.mouse, m.pointingstick, m.touchpad, m.group }, { true, false, false, tp.group })
        local ts = by_event(devices, "event4")
        T.eq({ ts.touchscreen, ts.mouse, ts.width_mm, ts.integration }, { true, false, 349, "internal" })
        local bt = by_event(devices, "event26")
        T.eq({ bt.touchpad, bt.integration, bt.bus, bt.external_mouse }, { true, "external", "bluetooth", false })
        local keyd = by_event(devices, "event20")
        T.eq({ keyd.mouse, keyd.bus, keyd.integration, keyd.width_mm, keyd.dpi, keyd.group }, { true, "", nil, nil, nil, nil })
    end)

    T.test("external_mouse: false for the four ID_INPUT_MOUSE traps of the machine", function()
        local devices = scan(MACHINE)
        for _, ev in ipairs({ "event10", "event14", "event20", "event25" }) do
            local d = by_event(devices, ev)
            T.ok(d.mouse, ev .. " is ID_INPUT_MOUSE")
            T.eq(d.external_mouse, false, ev)
        end
    end)

    T.test("external_mouse: a USB mouse, a Bluetooth mouse, an external pointing stick", function()
        local devices = scan({
            { name = "Logitech USB Receiver", event = 7, udev = "ID_INPUT=1\nID_INPUT_MOUSE=1\nID_BUS=usb\nMOUSE_DPI=1000@125\n" },
            { name = "MX Anywhere", event = 8, udev = "ID_INPUT=1\nID_INPUT_MOUSE=1\nID_BUS=bluetooth\n" },
            { name = "TPPS/2 Elan TrackPoint", event = 9, udev = "ID_INPUT=1\nID_INPUT_POINTINGSTICK=1\nID_BUS=i8042\nID_INTEGRATION=external\n" },
            { name = "TPPS/2 IBM TrackPoint", event = 12, udev = "ID_INPUT=1\nID_INPUT_POINTINGSTICK=1\nID_BUS=i8042\nID_INTEGRATION=internal\n" },
            { name = "USB Pointing Stick", event = 13, udev = "ID_INPUT=1\nID_INPUT_POINTINGSTICK=1\nID_BUS=usb\n" },
            { name = "Wacom Tablet", event = 15, udev = "ID_INPUT=1\nID_INPUT_TABLET=1\nID_BUS=usb\n" },
            { name = "USB Touchpad", event = 16, udev = "ID_INPUT=1\nID_INPUT_TOUCHPAD=1\nID_BUS=usb\nID_INTEGRATION=external\n" },
        })
        local function ext(ev) return by_event(devices, ev).external_mouse end
        T.eq(ext("event7"), true, "USB mouse")
        T.eq(ext("event8"), true, "Bluetooth mouse")
        T.eq(ext("event9"), true, "pointing stick, ID_INTEGRATION=external")
        T.eq(ext("event12"), false, "internal pointing stick on i8042")
        T.eq(ext("event13"), true, "pointing stick on USB")
        T.eq(ext("event15"), false, "a tablet is not a mouse")
        T.eq(ext("event16"), false, "an external touchpad is not an external mouse")
        T.ok(by_event(devices, "event15").tablet)
    end)

    T.test("integration: ID_INTEGRATION first, then ID_INPUT_TOUCHPAD_INTEGRATION", function()
        local devices = scan({
            { name = "A", event = 1, udev = "ID_INPUT_TOUCHPAD=1\nID_INTEGRATION=internal\nID_INPUT_TOUCHPAD_INTEGRATION=external\n" },
            { name = "B", event = 2, udev = "ID_INPUT_TOUCHPAD=1\nID_INPUT_TOUCHPAD_INTEGRATION=external\n" },
            { name = "C", event = 3, udev = "ID_INPUT_TOUCHPAD=1\n" },
            { name = "D", event = 4, udev = "ID_INPUT_TOUCHPAD=1\nID_INTEGRATION=weird\n" },
            { name = "E", event = 5, udev = "ID_INPUT_TOUCHPAD=1\nID_INTEGRATION=external\nID_INPUT_TOUCHPAD_INTEGRATION=internal\n" },
        })
        T.eq(by_event(devices, "event1").integration, "internal")
        T.eq(by_event(devices, "event2").integration, "external")
        T.eq(by_event(devices, "event3").integration, nil)
        T.eq(by_event(devices, "event4").integration, nil)
        T.eq(by_event(devices, "event5").integration, "external")
    end)

    T.test("MOUSE_DPI: the first value; a malformed one is nil", function()
        local devices = scan({
            { name = "A", event = 1, udev = "ID_INPUT_MOUSE=1\nMOUSE_DPI=1000@125\n" },
            { name = "B", event = 2, udev = "ID_INPUT_MOUSE=1\nMOUSE_DPI=400@1000 800@1000 *1600@1000\n" },
            { name = "C", event = 3, udev = "ID_INPUT_MOUSE=1\nMOUSE_DPI=*1200@500 800@500\n" },
            { name = "D", event = 4, udev = "ID_INPUT_MOUSE=1\nMOUSE_DPI=fast\n" },
            { name = "E", event = 5, udev = "ID_INPUT_MOUSE=1\nID_INPUT_WIDTH_MM=oops\n" },
        })
        T.eq(by_event(devices, "event1").dpi, 1000)
        T.eq(by_event(devices, "event2").dpi, 400)
        T.eq(by_event(devices, "event3").dpi, 1200)
        T.eq(by_event(devices, "event4").dpi, nil)
        T.eq(by_event(devices, "event5").dpi, nil)
        T.eq(by_event(devices, "event5").width_mm, nil)
    end)

    T.test("homonyms: one node gets its exact name only", function()
        local devices = scan(MACHINE)
        local tp = by_event(devices, "event11")
        T.eq(P.block_names(tp, devices), { "ven_06cb:00-06cb:cff9-touchpad" })
        T.eq(P.is_unique(tp), true)
        T.eq(P.is_unique(by_event(devices, "event14")), true)
    end)

    T.test("homonyms: two touchpads with one name get name and name-1", function()
        local devices = scan({
            { name = "Dual Pad", event = 1, udev = "ID_INPUT_TOUCHPAD=1\n" },
            { name = "Dual Pad", event = 2, udev = "ID_INPUT_TOUCHPAD=1\n" },
        })
        T.eq(#devices, 2)
        T.eq({ devices[1].count, devices[2].count }, { 2, 2 })
        T.eq(P.block_names(devices[1], devices), { "dual-pad", "dual-pad-1" })
        T.eq(P.block_names(devices[2], devices), { "dual-pad", "dual-pad-1" })
        T.eq(P.is_unique(devices[1]), false)
    end)

    T.test("homonyms: three touchpads go up to name-2", function()
        local devices = scan({
            { name = "Pad", event = 1, udev = "ID_INPUT_TOUCHPAD=1\n" },
            { name = "Pad", event = 2, udev = "ID_INPUT_TOUCHPAD=1\n" },
            { name = "Pad", event = 3, udev = "ID_INPUT_TOUCHPAD=1\n" },
        })
        T.eq(P.block_names(devices[3], devices), { "pad", "pad-1", "pad-2" })
    end)

    T.test("homonyms: a touchpad and a mouse with one name give nil and a reason", function()
        local devices = scan({
            { name = "Combo", event = 1, udev = "ID_INPUT_TOUCHPAD=1\n" },
            { name = "Combo", event = 2, udev = "ID_INPUT_MOUSE=1\nID_BUS=usb\n" },
        })
        for _, d in ipairs(devices) do
            local names, why = P.block_names(d, devices)
            T.eq(names, nil)
            T.eq(type(why), "string")
            T.has(why, "combo")
            T.hasnt(why, "\n")
        end
    end)

    T.test("homonyms: two mice with one name get name and name-1, a mouse and a touchpad or a stick are refused", function()
        local devices = scan({
            { name = "Twin", event = 1, udev = "ID_INPUT_MOUSE=1\nID_BUS=usb\n" },
            { name = "Twin", event = 2, udev = "ID_INPUT_MOUSE=1\nID_BUS=usb\n" },
            { name = "Mixed", event = 3, udev = "ID_INPUT_MOUSE=1\n" },
            { name = "Mixed", event = 4, udev = "ID_INPUT_TOUCHPAD=1\n" },
            { name = "Nub", event = 5, udev = "ID_INPUT_MOUSE=1\nID_INPUT_POINTINGSTICK=1\n" },
            { name = "Nub", event = 6, udev = "ID_INPUT_MOUSE=1\n" },
        })
        T.eq(P.block_names(devices[1], devices), { "twin", "twin-1" })
        T.eq(P.block_names(devices[2], devices), { "twin", "twin-1" })
        local names, why = P.block_names(devices[3], devices)
        T.eq(names, nil)
        T.has(why, "is a pointer that is not a mouse (event4)")
        T.has(select(2, P.block_names(devices[4], devices)), "is a pointer that is not a touchpad (event3)")
        T.eq(select(1, P.block_names(devices[5], devices)), nil, "a pointing stick has no mouse block, with or without a homonym")
        T.eq(select(1, P.block_names(devices[6], devices)), nil, "a mouse named like a stick is refused")
    end)

    T.test("is_mouse: a mouse that is neither a touchpad nor a pointing stick", function()
        T.eq(P.is_mouse({ mouse = true }), true)
        T.eq(P.is_mouse({ mouse = true, pointingstick = true }), false)
        T.eq(P.is_mouse({ mouse = true, touchpad = true }), false)
        T.eq(P.is_mouse({ touchpad = true }), false)
        T.eq(P.is_mouse({}), false)
    end)

    T.test("homonyms: a pointing stick or a mouse alone with a homonym is refused too", function()
        local devices = scan({
            { name = "Stick", event = 1, udev = "ID_INPUT_POINTINGSTICK=1\n" },
            { name = "Stick", event = 2, udev = "ID_INPUT_POINTINGSTICK=1\n" },
        })
        T.eq(select(1, P.block_names(devices[1], devices)), nil)
    end)

    T.test("homonyms: a keyboard with the same name is counted but does not stop the suffixes", function()
        local devices = scan({
            { name = "Dual Pad", event = 1, handlers = "kbd event1", udev = "ID_INPUT_KEY=1\nID_INPUT_KEYBOARD=1\n" },
            { name = "Dual Pad", event = 2, udev = "ID_INPUT_TOUCHPAD=1\n" },
        })
        T.eq(#devices, 1)
        T.eq(devices[1].count, 2)
        T.eq(P.block_names(devices[1], devices), { "dual-pad", "dual-pad-1" })
        T.eq(P.is_unique(devices[1]), false)
    end)

    T.test("homonyms: a touchscreen or a tablet with the same name is not a pointer", function()
        local devices = scan({
            { name = "Same", event = 1, udev = "ID_INPUT_TOUCHPAD=1\n" },
            { name = "Same", event = 2, udev = "ID_INPUT_TOUCHSCREEN=1\n" },
        })
        T.eq(P.block_names(devices[1], devices), { "same", "same-1" })
    end)

    T.test("homonyms compare the Hyprland name, not the kernel one", function()
        local devices = scan({
            { name = "My Pad", event = 1, udev = "ID_INPUT_TOUCHPAD=1\n" },
            { name = "MY PAD", event = 2, udev = "ID_INPUT_TOUCHPAD=1\n" },
        })
        T.eq(devices[1].count, 2)
        T.eq(P.block_names(devices[1], devices), { "my-pad", "my-pad-1" })
    end)

    T.test("is_unique: unique and not a keyboard", function()
        local devices = scan({
            { name = "Mouse", event = 1, udev = "ID_INPUT_MOUSE=1\n" },
            { name = "Mouse Keys", event = 2, udev = "ID_INPUT_MOUSE=1\nID_INPUT_KEY=1\n" },
        })
        T.eq(P.is_unique(devices[1]), true)
        T.eq(P.is_unique(devices[2]), false)
        T.eq(devices[2].count, 2)
        -- The key flag alone (count 1) also keeps a device from being unique.
        local pad = scan({ { name = "Pen", event = 1, udev = "ID_INPUT_TABLET=1\nID_INPUT_KEY=1\n" } })[1]
        T.eq({ pad.count, pad.key, P.is_unique(pad) }, { 1, true, false })
    end)

    T.test("a node with no event handler is not a device and is not counted", function()
        local devices = scan({
            { name = "Pad", event = 1, udev = "ID_INPUT_TOUCHPAD=1\n" },
            { name = "Pad", event = 2, handlers = "js0", udev = "ID_INPUT_TOUCHPAD=1\n" },
        })
        T.eq(#devices, 1)
        T.eq(devices[1].count, 1)
    end)

    T.test("an empty name is Hyprland's unknown-device", function()
        local devices = scan({ { name = "", event = 1, udev = "ID_INPUT_MOUSE=1\n" } })
        T.eq(devices[1].name, "unknown-device")
        T.eq(devices[1].kernel, "")
    end)

    T.test("an unreadable /proc file is a problem and no device", function()
        local devices, problems = P.scan(function() return nil end)
        T.eq(devices, {})
        T.eq(#problems, 1)
        T.has(problems[1], "/proc/bus/input/devices")
    end)

    T.test("a missing udev file or /sys file: the pointer stays listed, flags false, a problem says so", function()
        local read = fake({
            { name = "No Udev", event = 1, handlers = "event1 mouse0" },
            { name = "No Sys", event = 2, handlers = "event2 mouse1", nosys = true, udev = "ID_INPUT_MOUSE=1\n" },
            { name = "Some Keyboard", event = 3, handlers = "kbd event3" },
            { name = "Fine", event = 4, handlers = "event4 mouse2", udev = "ID_INPUT_MOUSE=1\nID_BUS=usb\n" },
        })
        local devices, problems = P.scan(read)
        T.eq(#devices, 3, "the keyboard without udev data is not listed")
        local a = by_event(devices, "event1")
        T.eq({ a.name, a.touchpad, a.mouse, a.pointingstick, a.touchscreen, a.tablet, a.key, a.external_mouse, a.bus, a.count },
            { "no-udev", false, false, false, false, false, false, false, "", 1 })
        T.eq({ a.integration, a.width_mm, a.dpi, a.group }, { nil, nil, nil, nil })
        T.eq(by_event(devices, "event2").mouse, false)
        T.eq(by_event(devices, "event4").external_mouse, true)
        T.eq(#problems, 2)
        T.has(problems, "event1")
        T.has(problems, "event2")
    end)

    T.test("scan reads only /proc, /sys/class/input/eventN/dev and /run/udev/data", function()
        local seen = {}
        local read, files = fake(MACHINE)
        P.scan(function(path) seen[path] = true; return read(path) end)
        local n = 0
        for path in pairs(seen) do
            n = n + 1
            T.ok(path == "/proc/bus/input/devices" or path:match("^/sys/class/input/event%d+/dev$") or path:match("^/run/udev/data/c13:%d+$"), path)
        end
        T.ok(n > 3)
    end)

    T.test("the minor comes from the /sys file, it is not computed", function()
        local devices = scan({ { name = "Odd", event = 5, minor = 200, udev = "ID_INPUT_MOUSE=1\n" } })
        T.eq(#devices, 1)
        T.ok(devices[1].mouse)
    end)

    T.test("the default reader returns tables on this very machine (read only)", function()
        local devices, problems = P.scan()
        T.eq(type(devices), "table")
        T.eq(type(problems), "table")
    end)
end
