--!strict
-- Inbox pill: the Inbox layout's session list, in the Top tabs layout. A button at the titlebar's
-- end (or ⌘L) opens a popover with the sessions that are blocked on you (a permission or a
-- question), the ones working, and the recent ones, a dot marking those that finished while you
-- weren't looking; a click opens the session in its tab, and resting on a card shows its context.
--
-- Plugins can only add titlebar items at the titlebar's trailing end, so the button sits there
-- rather than beside Home, Search and Automations, which the app draws itself. The host draws a
-- titlebar item as a tinted pill with a label, so the plugin draws its own button instead, in
-- the window overlay, styled as the titlebar's nav buttons (`nav_button`: 36 x 28, a 16 pt icon
-- in icon-weak, the hover and pressed washes). The titlebar item stays, with no label, under the
-- button: it keeps the tab strip from running under it.

local plugin = require("@opencode/plugin")
local ui = require("@opencode/ui")
local model = require("@self/model")
local view = require("@self/view")
local hover = require("@self/hover")

local ITEM = "inbox"
local POPOVER = "inbox"
-- The button's key, which the popover hangs from.
local TRIGGER = "inbox-pill-trigger"
-- Where the titlebar's nav buttons sit: 8 down, 28 tall.
local TOP = 8
-- From the window's end to the button, so it centers on the titlebar item's 20 pt circle: 24 in,
-- or 8 in a narrow window (`titlebar.rs`).
local END = 16
local END_NARROW = 0
-- Recent shows this many before Show more, as the built-in Inbox does.
local RECENT_LIMIT = 10
-- And at most this many after it.
local RECENT_MAX = 60
-- The app's own server's sessions read for their read marks and run starts.
local READ_LIMIT = 200
-- How long a burst of server events settles before the plugin reads again.
local SETTLE = 0.4
-- The server events that change what a card shows.
local EVENTS = {
    "session.created",
    "session.deleted",
    "session.archived",
    "session.unarchived",
    "session.idle",
    "session.viewed",
    "session.execution.",
    "permission.",
    "form.",
}

type ReadState = "idle" | "running" | "again"

local function num(v: any): number?
    return if type(v) == "number" then v else nil
end

local function str(v: any): string?
    return if type(v) == "string" and v ~= "" then v else nil
end

return plugin.defineWindow(function(ctx)
    local Sessions = ctx:GetService("Sessions")
    local Servers = ctx:GetService("Servers")
    local Server = ctx:GetService("Server")
    local Popover = ctx:GetService("Popover")
    local Tabs = ctx:GetService("Tabs")
    local I18n = ctx:GetService("I18n")
    local System = ctx:GetService("System")
    local Theme = ctx:GetService("Theme")
    local Store = ctx:GetService("Store")
    local Layout = ctx:GetService("Layout")
    local Commands = ctx:GetService("Commands")
    local Dialog = ctx:GetService("Dialog")

    local expanded = Store:Value("recentExpanded", false)
    local changed = ctx:CreateSignal()
    local filter = ctx:CreateEditor()

    local sections = model.empty()
    local extra = model.emptyExtra()
    local digest = ""
    -- Which card's context shows beside the list (`hover.luau`).
    local hoverState = hover.initial
    local hoverStep: (event: hover.Event) -> ()
    hoverStep = function(event)
        local next, effects = hover.step(hoverState, event)
        hoverState = next
        for _, effect in effects do
            if effect.type == "redraw" then
                changed:Fire()
            else
                local token = effect.token
                task.delay(effect.seconds, function()
                    hoverStep({ type = "timer", token = token })
                end)
            end
        end
    end

    local function routed(): { [string]: boolean }
        local ids: { [string]: boolean } = {}
        local current = Sessions:Routed()
        if current then
            ids[current.id] = true
            if current.parentId then
                ids[current.parentId] = true
            end
        end
        return ids
    end

    -- Sorts the sessions again. The button redraws when its counts change; an open popover on
    -- any change, so titles and states stay current.
    local function recompute(force: boolean?)
        extra.routed = routed()
        local nextSections = model.sections(Sessions:List({ server = "*" }), RECENT_MAX, extra)
        local nextDigest = model.digest(nextSections)
        sections = nextSections
        if force or nextDigest ~= digest or Popover:IsOpen(POPOVER) then
            digest = nextDigest
            changed:Fire()
        end
    end

    -- Sessions change in bursts while a turn streams: sort them at most every 250 ms.
    local queued = false
    local function soon()
        if queued then
            return
        end
        queued = true
        task.delay(0.25, function()
            queued = false
            recompute()
        end)
    end
    Sessions.Changed:Connect(soon)
    Sessions.RoutedChanged:Connect(soon)
    Servers.Changed:Connect(soon)
    expanded.Changed:Connect(function()
        changed:Fire()
    end)

    ---------------------------------------------------------------------------------------------
    -- What the app's own server adds: each session's read mark and run start, and what each
    -- blocked session waits for.

    local function get(path: string): any?
        local res = Server:RequestAsync("GET", "local:" .. path)
        return if res.ok then res.json else nil
    end

    local function location(directory: string): string
        return `?location%5Bdirectory%5D={Server:EncodeUri(directory)}`
    end

    local function permissionOf(item: any): model.Blocked
        local resources = if type(item.resources) == "table" then table.concat(item.resources, ", ") else ""
        local text = str(item.message) or (if resources ~= "" then `{item.action or ""}: {resources}` else (str(item.action) or ""))
        return {
            kind = "permission",
            text = text,
            options = { I18n:T("permission.once"), I18n:T("permission.always"), I18n:T("permission.deny") },
        }
    end

    local function optionLabel(o: any): string?
        if type(o) == "string" then
            return o
        elseif type(o) == "table" then
            return str(o.label) or str(o.title) or str(o.value) or str(o.name)
        end
        return nil
    end

    local function questionOf(item: any): model.Blocked
        local field: any = nil
        if type(item.fields) == "table" then
            for _, f in item.fields do
                if type(f) == "table" and not f.hidden and (str(f.title) or str(f.description)) then
                    field = f
                    break
                end
            end
        end
        local text = (field and (str(field.title) or str(field.description))) or str(item.title) or ""
        local options: { string } = {}
        if field and type(field.options) == "table" then
            for _, o in field.options do
                local label = optionLabel(o)
                if label then
                    table.insert(options, label)
                end
            end
        end
        return { kind = "question", text = text, options = options }
    end

    local function readOnce()
        local json = get(`/api/session?limit={READ_LIMIT}&order=desc`)
        if type(json) ~= "table" or type(json.data) ~= "table" then
            return
        end
        local reads: { [string]: model.Read } = {}
        local parents: { [string]: string } = {}
        for _, s in json.data do
            if type(s) == "table" and type(s.id) == "string" then
                local t = if type(s.time) == "table" then s.time else {}
                reads[s.id] = { idle = num(t.idle), viewed = num(t.viewed), busy = num(t.busy) }
                if type(s.parentID) == "string" then
                    parents[s.id] = s.parentID
                end
            end
        end
        extra.reads = reads
        recompute()

        -- Up a session's parents to its family's root.
        local function rootOf(id: string): string
            local cur = id
            for _ = 1, 32 do
                local parent = parents[cur]
                if parent == nil then
                    local s = Sessions:Get(cur)
                    parent = s and s.parentId
                end
                if parent == nil then
                    return cur
                end
                cur = parent
            end
            return cur
        end

        local blocked: { [string]: model.Blocked } = {}
        local dirs: { [string]: boolean } = {}
        for _, e in sections.needs do
            if e.session.serverId == "local" and e.session.directory ~= "" then
                dirs[e.session.directory] = true
            end
        end
        for dir in dirs do
            local perms = get("/api/permission/request" .. location(dir))
            if type(perms) == "table" and type(perms.data) == "table" then
                for _, item in perms.data do
                    if type(item) == "table" and type(item.sessionID) == "string" then
                        local root = rootOf(item.sessionID)
                        blocked[root] = blocked[root] or permissionOf(item)
                    end
                end
            end
            local forms = get("/api/form" .. location(dir))
            if type(forms) == "table" and type(forms.data) == "table" then
                for _, item in forms.data do
                    if type(item) == "table" and type(item.sessionID) == "string" then
                        local root = rootOf(item.sessionID)
                        blocked[root] = blocked[root] or questionOf(item)
                    end
                end
            end
        end
        extra.blocked = blocked
    end

    -- One read at a time: a read asked for while one runs runs once more after it.
    local reading: ReadState = "idle"
    local function read()
        if reading ~= "idle" then
            reading = "again"
            return
        end
        reading = "running"
        task.spawn(function()
            while true do
                reading = "running"
                pcall(readOnce)
                if reading ~= "again" then
                    break
                end
            end
            reading = "idle"
            recompute(true)
        end)
    end

    -- A burst of the server's events reads once, `SETTLE` after the first.
    local settling = false
    local function readSoon()
        if settling then
            return
        end
        settling = true
        task.delay(SETTLE, function()
            settling = false
            read()
        end)
    end
    for _, prefix in EVENTS do
        Server:OnEvent(prefix):Connect(function(event: ServerEvent)
            if event.serverId == "local" then
                readSoon()
            end
        end)
    end

    ---------------------------------------------------------------------------------------------
    -- The popover.

    -- While the popover shows, its ages tick.
    local ticking = false
    local function tick()
        if ticking then
            return
        end
        ticking = true
        task.spawn(function()
            while true do
                task.wait(20)
                if not Popover:IsOpen(POPOVER) then
                    break
                end
                changed:Fire()
            end
            ticking = false
        end)
    end

    local function toggle()
        local opening = not Popover:IsOpen(POPOVER)
        hoverStep({ type = "reset" })
        if opening then
            filter:SetText("")
            recompute(true)
            read()
        end
        Popover:Toggle({
            id = POPOVER,
            anchorKey = TRIGGER,
            triggerKey = TRIGGER,
            side = "bottom",
            align = "end",
            gap = 6,
        })
        if opening then
            tick()
            task.defer(function()
                filter:Focus()
            end)
        end
    end

    local function open(e: model.Entry)
        hoverStep({ type = "reset" })
        Tabs:Open({ server = e.session.serverId, sessionId = e.session.id })
        Popover:Close()
    end

    local function query(): string
        local text = string.lower(filter:Text())
        return (string.gsub(text, "^%s+", ""))
    end

    -- The first card the filter leaves, for Enter.
    local function first(): model.Entry?
        local q = query()
        for _, group in { sections.needs, sections.working, sections.recent } do
            for _, e in group do
                if model.matches(e, q) then
                    return e
                end
            end
        end
        return nil
    end

    filter.Changed:Connect(function()
        hoverStep({ type = "reset" })
        changed:Fire()
    end)
    filter.Submitted:Connect(function()
        local e = first()
        if e then
            open(e)
        end
    end)

    local function serverName(key: string): string
        for _, s in Servers:List() do
            if s.key == key and not s.isLocal then
                return s.name
            end
        end
        -- The app's own server, as its picker names it.
        return I18n:T("server.this")
    end

    ctx:AddPopover({
        id = POPOVER,
        title = I18n:T("inbox"),
        render = function(v, _props)
            local ids = routed()
            local current = Sessions:Routed()
            local more = expanded:Get() == true
            local h = hover.shown(hoverState)
            local q = query()
            local version = `{changed:Version()}:{current and current.id or ""}:{more}:{q}:{h or ""}:{Theme:Current().id}:{Theme:IsDark()}:{I18n:Locale().id}`
            return v:Memo("inbox", version, function()
                return view.render(v, {
                    I18n = I18n,
                    sections = sections,
                    routed = ids,
                    now = System:Now(),
                    expanded = more,
                    limit = RECENT_LIMIT,
                    query = q,
                    filter = filter,
                    hovered = h,
                    serverName = serverName,
                    open = open,
                    hover = function(e, entered)
                        local key = view.key(e)
                        hoverStep(if entered then { type = "entered", key = key } else { type = "left", key = key })
                    end,
                    hoverCard = function(entered)
                        hoverStep(if entered then { type = "card.entered" } else { type = "card.left" })
                    end,
                    dismiss = function()
                        hoverStep({ type = "reset" })
                        Popover:Close()
                    end,
                    toggleMore = function()
                        expanded:Set(not more)
                    end,
                })
            end)
        end,
    })

    ctx:AddCommand({
        id = "toggle",
        title = I18n:T("command.toggle"),
        description = I18n:T("command.toggle.description"),
        keywords = "inbox blocked attention working recent unread sessions",
        bind = "mod+l",
        run = function()
            toggle()
            return nil
        end,
    })

    ---------------------------------------------------------------------------------------------
    -- The titlebar button.

    -- Holds the button's place at the titlebar's end; the button covers it. The overlay draws
    -- above the app's dialogs and their scrim, so while one is open neither shows.
    local item = ctx:AddTitlebarItem({
        id = ITEM,
        show = function()
            if Dialog:AnyOpen() then
                return nil
            end
            return { label = "", title = I18n:T("inbox"), icon = "inbox" }
        end,
        run = toggle,
    })

    -- The host reads the item's `show` again only on a refresh: when a dialog opens or closes,
    -- the button's render (which follows dialogs) asks for one.
    local dialogShown = false

    -- The button, over the titlebar item.
    ctx:AddSlot({
        id = "trigger",
        at = "window.overlay",
        render = function(v, _props)
            local dialog = Dialog:AnyOpen()
            if dialog ~= dialogShown then
                dialogShown = dialog
                task.defer(function()
                    item:Refresh()
                end)
            end
            if dialog then
                return nil
            end
            local open = Popover:IsOpen(POPOVER)
            local needs, working = #sections.needs, #sections.working
            local narrow = Layout:Narrow()
            local keys = Commands:Keybind(`{ctx.id}.toggle`)
            local version = `{open}:{needs}:{working}:{narrow}:{keys or ""}:{Theme:Current().id}:{Theme:IsDark()}:{I18n:Locale().id}`
            return v:Memo("trigger", version, function()
                local title = I18n:T("pill.title", { needs = needs, working = working })
                -- An opaque backing in the titlebar's color (the window's deep background, which
                -- bg-weak names) hides the item's circle under the button, whose own hover wash is
                -- translucent.
                return ui.box({ pin = { top = TOP, right = if narrow then END_NARROW else END }, w = 36, h = 28, fill = "bg-weak" }, {
                    ui.row({
                        key = TRIGGER,
                        role = "button",
                        label = title,
                        help = if keys then `{I18n:T("inbox")}  {keys}` else I18n:T("inbox"),
                        w = 36,
                        h = 28,
                        center = true,
                        radius = 6,
                        hover = "surface-hover",
                        press = "surface-press",
                        hoverTransition = "instant",
                        fill = if open then "surface-press" else nil,
                        onPress = v:Handler(toggle),
                    }, {
                        ui.icon(if needs > 0 then "inbox-alert" else "inbox", { size = 16, color = if open then "icon-base" else "icon-weak" }),
                    }),
                })
            end)
        end,
    })

    task.defer(function()
        recompute(true)
        read()
    end)
end)