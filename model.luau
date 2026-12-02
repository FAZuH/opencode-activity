--!strict
-- The Inbox's groups, from the sessions the app holds: every root session of every connected
-- server, sorted by what it needs from you. It mirrors the built-in Inbox layout's rules
-- (`session/inbox/model.rs`) as far as the plugin API reaches: a permission or a question
-- anywhere in a session's subagent family puts it in Needs attention, a running family puts it
-- in Working, and the rest is Recent, newest first.

export type Status = "approval" | "input" | "working" | "failed" | "idle"

export type Entry = {
    session: Session,
    status: Status,
    -- Milliseconds since the Unix epoch the row's age counts from.
    since: number,
}

export type Sections = {
    needs: { Entry },
    working: { Entry },
    recent: { Entry },
    -- How many settled sessions there are in all, before Recent's cap.
    recentTotal: number,
}

local M = {}

local function uid(server: string, id: string): string
    return `{server}\0{id}`
end

function M.empty(): Sections
    return { needs = {}, working = {}, recent = {}, recentTotal = 0 }
end

type Family = {
    root: Session,
    approval: boolean,
    input: boolean,
    busy: boolean,
}

-- `list` is every session the app holds, roots and subagents, across servers. `limit` caps
-- Recent; `recentTotal` says how many there were.
function M.sections(list: { Session }, limit: number): Sections
    local byUid: { [string]: Session } = {}
    for _, s in list do
        byUid[uid(s.serverId, s.id)] = s
    end

    -- A subagent's root: up its parents while the app holds them.
    local function rootOf(s: Session): Session
        local cur = s
        for _ = 1, 32 do
            local parent = cur.parentId
            if parent == nil then
                break
            end
            local up = byUid[uid(cur.serverId, parent)]
            if up == nil then
                break
            end
            cur = up
        end
        return cur
    end

    local families: { [string]: Family } = {}
    local order: { string } = {}
    for _, s in list do
        local root = rootOf(s)
        -- A subagent whose root the app doesn't hold has no row of its own.
        if root.parentId == nil then
            local key = uid(root.serverId, root.id)
            local f = families[key]
            if f == nil then
                f = { root = root, approval = false, input = false, busy = false }
                families[key] = f
                table.insert(order, key)
            end
            if s.status == "waiting-permission" then
                f.approval = true
            elseif s.status == "waiting-question" then
                f.input = true
            end
            if s.busy or s.status == "busy" then
                f.busy = true
            end
        end
    end

    local out = M.empty()
    local settled: { Entry } = {}
    for _, key in order do
        local f = families[key]
        local s = f.root
        local updated = s.updated or s.created or 0
        local status: Status = if f.approval
            then "approval"
            elseif f.input then "input"
            elseif f.busy then "working"
            elseif s.status == "error" then "failed"
            else "idle"
        local e: Entry = { session = s, status = status, since = updated }
        if status == "approval" or status == "input" then
            table.insert(out.needs, e)
        elseif status == "working" then
            table.insert(out.working, e)
        else
            table.insert(settled, e)
        end
    end

    -- Ties break on the id, so rows never trade places between renders.
    local function older(a: Entry, b: Entry): boolean
        if a.since ~= b.since then
            return a.since < b.since
        end
        return a.session.id < b.session.id
    end
    -- Needs attention: the longest waiting first.
    table.sort(out.needs, older)
    -- Working: in the order runs started (`created` as the closest the API gives), so a busy
    -- session's stream of updates doesn't reshuffle the group.
    table.sort(out.working, function(a, b)
        local ca, cb = a.session.created or 0, b.session.created or 0
        if ca ~= cb then
            return ca < cb
        end
        return a.session.id < b.session.id
    end)
    -- Recent: newest first.
    table.sort(settled, function(a, b)
        return older(b, a)
    end)
    out.recentTotal = #settled
    for i = 1, math.min(limit, #settled) do
        table.insert(out.recent, settled[i])
    end
    return out
end

-- What the titlebar item and a closed popover care about: the counts, and which sessions wait.
function M.digest(s: Sections): string
    local ids = {}
    for _, e in s.needs do
        table.insert(ids, e.session.id)
    end
    return `{#s.needs}:{#s.working}:{table.concat(ids, ",")}`
end

-- A folder's last part, for the line under a row's title.
function M.folder(directory: string): string
    local name = string.match(directory, "([^/\\]+)[/\\]*$")
    return name or directory
end

return M
