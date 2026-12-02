--!strict
-- Inbox pill: the Inbox layout's session list, in the Top tabs layout. A titlebar item opens a
-- popover with the sessions that need you (a permission or a question), the ones working, and
-- the recent ones; a click opens the session in its tab.
--
-- Plugins can only add titlebar items at the titlebar's trailing end, so the pill sits there
-- rather than beside Home, Search and Automations, which the app draws itself.

local plugin = require("@opencode/plugin")
local model = require("@self/model")
local view = require("@self/view")

local ITEM = "inbox"
local POPOVER = "inbox"
-- Recent shows this many before Show more, as the built-in Inbox does.
local RECENT_LIMIT = 10
-- And at most this many after it.
local RECENT_MAX = 60

return plugin.defineWindow(function(ctx)
    local Sessions = ctx:GetService("Sessions")
    local Servers = ctx:GetService("Servers")
    local Popover = ctx:GetService("Popover")
    local Tabs = ctx:GetService("Tabs")
    local I18n = ctx:GetService("I18n")
    local System = ctx:GetService("System")
    local Theme = ctx:GetService("Theme")
    local Store = ctx:GetService("Store")

    local expanded = Store:Value("recentExpanded", false)
    -- The host keys a titlebar item's pill `plugin-titlebar-<plugin>.<item>`.
    local anchor = `plugin-titlebar-{ctx.id}.{ITEM}`
    local changed = ctx:CreateSignal()

    local sections = model.empty()
    local digest = ""

    -- Reads the sessions again. The pill redraws when its counts change; an open popover on any
    -- change, so titles and states stay current.
    local function recompute(force: boolean?)
        local nextSections = model.sections(Sessions:List({ server = "*" }), RECENT_MAX)
        local nextDigest = model.digest(nextSections)
        sections = nextSections
        if force or nextDigest ~= digest or Popover:IsOpen(POPOVER) then
            digest = nextDigest
            changed:Fire()
        end
    end

    -- Sessions change in bursts while a turn streams: read them at most every 250 ms.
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
        if opening then
            recompute(true)
        end
        Popover:Toggle({
            id = POPOVER,
            anchorKey = anchor,
            triggerKey = anchor,
            side = "bottom",
            align = "end",
            gap = 6,
        })
        if opening then
            tick()
        end
    end

    local function open(e: model.Entry)
        Tabs:Open({ server = e.session.serverId, sessionId = e.session.id })
        Popover:Close()
    end

    ctx:AddTitlebarItem({
        id = ITEM,
        show = function()
            local needs, working = #sections.needs, #sections.working
            local label = if needs > 0
                then I18n:T("pill.needs", { count = needs })
                elseif working > 0 then I18n:T("pill.working", { count = working })
                else I18n:T("inbox")
            return {
                label = label,
                title = I18n:T("pill.title", { needs = needs, working = working }),
                icon = if needs > 0 then "inbox-alert" else "inbox",
            }
        end,
        run = toggle,
    })

    ctx:AddPopover({
        id = POPOVER,
        title = I18n:T("inbox"),
        render = function(v, _props)
            local routed: { [string]: boolean } = {}
            local current = Sessions:Routed()
            if current then
                routed[current.id] = true
                if current.parentId then
                    routed[current.parentId] = true
                end
            end
            local more = expanded:Get() == true
            local version = `{changed:Version()}:{current and current.id or ""}:{more}:{Theme:Current().id}:{Theme:IsDark()}:{I18n:Locale().id}`
            return v:Memo("inbox", version, function()
                return view.render(v, {
                    I18n = I18n,
                    sections = sections,
                    routed = routed,
                    now = System:Now(),
                    expanded = more,
                    limit = RECENT_LIMIT,
                    open = open,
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
        keywords = "inbox attention working recent sessions",
        run = function()
            toggle()
            return nil
        end,
    })

    task.defer(function()
        recompute(true)
    end)
end)
