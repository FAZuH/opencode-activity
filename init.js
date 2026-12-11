// Inbox: the session list a header widget opens as a centered dialog (or ⌘L), with the
// sessions blocked on you (a permission or a question), the ones working, and the recent ones; a
// click opens the session in its tab, and Reply opens a waiting request inside the dialog.
//
// The trigger is a native session-header button, so it sits with the context and panel widgets at
// the trailing end of the session header. The dialog is centered by the host, wherever the button
// sits.

// Keyboard: the dialog opens on Search; ↓ and ↑ go to the first and last row, the list is one Tab
// stop that ↑ ↓ Home End move through and Return opens, ← on a blocked row goes into its reply
// card (its answers take ↑ ↓ and Space or Return, Tab reaches the typed answer and Send), and
// Escape or → goes back to the row.
const plugin = require("@opencode/plugin");
const ui = require("@opencode/ui");
const model = require("./model");
const view = require("./view");
const reply = require("./reply");

const DIALOG = "inbox";
// The app's own server's live sessions (not archived) read for which still exist, their read
// marks and run starts.
const READ_LIMIT = 500;
// The most folders asked for pending questions and permissions per read.
const MAX_DIRS = 40;
// Fields for typed answers on the reply card: one per question that takes one, reused across cards.
const ANSWER_FIELDS = 6;
// How long a burst of server events settles before the plugin reads again.
const SETTLE = 0.4;
// The server events that change what a card shows.
const EVENTS = [
    "session.created",
    "session.deleted",
    "session.archived",
    "session.unarchived",
    "session.idle",
    "session.viewed",
    "session.execution.",
    "permission.",
    "form.",
];

function num(v) {
    return typeof v === "number" ? v : null;
}

function str(v) {
    return typeof v === "string" && v !== "" ? v : null;
}

function clamp(n, lo, hi) {
    return Math.max(lo, Math.min(hi, n));
}

module.exports = plugin.defineWindow((ctx) => {
    const Sessions = ctx.GetService("Sessions");
    const Servers = ctx.GetService("Servers");
    const Server = ctx.GetService("Server");
    const Tabs = ctx.GetService("Tabs");
    const I18n = ctx.GetService("I18n");
    const System = ctx.GetService("System");
    const Theme = ctx.GetService("Theme");
    const Store = ctx.GetService("Store");
    const Layout = ctx.GetService("Layout");
    const Dialog = ctx.GetService("Dialog");
    const Toast = ctx.GetService("Toast");
    const buttonHidden = Store.Value("buttonHidden", false);

    const changed = ctx.CreateSignal();
    const filter = ctx.CreateEditor();
    const answers = [];
    for (let i = 0; i < ANSWER_FIELDS; i++) {
        answers.push(ctx.CreateEditor());
    }
    // One field holds the keyboard at a time. A plugin field keeps claiming focus while its editor
    // says it's focused, so a field taking focus clears the others.
    const editors = [filter, ...answers];
    function focusOnly(target) {
        for (const field of editors) {
            if (field !== target && field.Focused()) {
                field.Blur();
            }
        }
        if (!target.Focused()) {
            target.Focus();
        }
    }
    for (const field of editors) {
        field.FocusChanged.Connect((on) => {
            if (on) {
                focusOnly(field);
            }
            // Draw again: a field takes the keyboard as it draws with its editor focused, and the
            // dialog's memo would otherwise keep the old draw.
            changed.Fire();
        });
    }

    let sections = model.empty();
    const extra = model.emptyExtra();
    // Requests answered from here, by id, with when: a read that began before the answer landed
    // still lists them, and mustn't put them back.
    const replied = {};
    // Project logos from each connected server, keyed by server and project id or canonical directory.
    // A project with no custom icon has an empty entry: it marks a known project root, so the view
    // stops there instead of borrowing a parent folder's logo, and its rows keep the folder initial.
    const projectIcons = {};
    const projectsRead = {};
    let iconsVersion = 0;
    let digest = "";
    let replyingKey = null;
    function replying() {
        if (replyingKey) {
            for (const e of sections.needs) {
                if (view.key(e) === replyingKey && (e.status === "approval" || e.status === "input")) {
                    return e;
                }
            }
        }
        return null;
    }
    function clearReply() {
        if (replyingKey == null) {
            return;
        }
        replyingKey = null;
        for (const field of answers) {
            if (field.Focused()) {
                field.Blur();
            }
            if (field.Text() !== "") {
                field.SetText("");
            }
        }
        changed.Fire();
    }

    function routed() {
        const ids = {};
        const current = Sessions.Routed();
        if (current) {
            ids[current.id] = true;
            if (current.parentId) {
                ids[current.parentId] = true;
            }
        }
        return ids;
    }

    // Sorts the sessions again. The widget redraws when its counts change; an open dialog on
    // any change, so titles and states stay current.
    function recompute(force) {
        extra.routed = routed();
        const previousReply = replying();
        const nextSections = model.sections(Sessions.List({ server: "*" }), extra);
        const nextDigest = model.digest(nextSections);
        sections = nextSections;
        const currentReply = replying();
        const previousRequest = previousReply ? previousReply.blocked : null;
        if (
            replyingKey &&
            (!currentReply ||
                (previousRequest && (!currentReply.blocked || currentReply.blocked.id !== previousRequest.id)))
        ) {
            clearReply();
            if (Dialog.IsOpen(DIALOG)) {
                focusOnly(filter);
            }
        }
        if (force || nextDigest !== digest || Dialog.IsOpen(DIALOG)) {
            digest = nextDigest;
            changed.Fire();
        }
    }

    // Sessions change in bursts while a turn streams: sort them at most every 250 ms.
    let queued = false;
    function soon() {
        if (queued) {
            return;
        }
        queued = true;
        task.delay(0.25, () => {
            queued = false;
            recompute();
        });
    }
    Sessions.Changed.Connect(soon);
    Sessions.RoutedChanged.Connect(soon);
    Servers.Changed.Connect(soon);

    // What the app's own server adds: each session's read mark and run start, and what each
    // blocked session waits for.

    async function getOn(path, server) {
        const res =
            server && server !== "local"
                ? await Server.RequestAsync("GET", path, undefined, { server })
                : await Server.RequestAsync("GET", "local:" + path);
        return res && res.ok ? res.json : null;
    }

    async function get(path) {
        return getOn(path, "local");
    }

    // The sidebar's project logo, when the server has one: a custom override wins over a URL.
    async function readProjects(server) {
        if (projectsRead[server]) {
            return;
        }
        projectsRead[server] = true;
        try {
            const projects = await getOn("/api/project", server);
            if (!Array.isArray(projects)) {
                return;
            }
            let added = false;
            for (const p of projects) {
                if (!p || typeof p !== "object" || typeof p.id !== "string") {
                    continue;
                }
                const icon = p.icon && typeof p.icon === "object" ? p.icon : null;
                const src = icon ? (str(icon.override) ?? str(icon.url)) : null;
                // Every project is registered, with its logo or an empty entry when it has none: the
                // empty entry is what stops the view's directory walk at this project's root.
                function put(key) {
                    if (!key) {
                        return;
                    }
                    const cur = projectIcons[key];
                    if (src) {
                        if (cur !== src) {
                            projectIcons[key] = src;
                            added = true;
                        }
                    } else if (cur === undefined) {
                        projectIcons[key] = "";
                        added = true;
                    }
                }
                put(model.iconKey(server, p.id));
                // Sessions can be in any folder of a project, with or without a project id.
                if (typeof p.canonical === "string" && p.canonical) {
                    put(model.dirKey(server, p.canonical));
                }
            }
            if (added) {
                iconsVersion++;
                changed.Fire();
            }
        } catch {
            // One server's missing project list leaves the rest of the inbox alone.
        }
    }

    // Which servers the sessions on screen come from.
    function sessionServers() {
        const ids = new Set();
        for (const group of [sections.needs, sections.working, sections.recent]) {
            for (const e of group) {
                ids.add(e.session.serverId);
            }
        }
        return [...ids];
    }

    function location(directory) {
        return `?location%5Bdirectory%5D=${Server.EncodeUri(directory)}`;
    }

    // `permission.asked`'s request, as Rune's dock reads it (`opencode-kit` `parse_permission`): its
    // message, else the action and what it acts on, and the tool's arguments as `key: value` lines.
    function permissionOf(item) {
        if (str(item.id) == null) {
            return null;
        }
        const resources = Array.isArray(item.resources) ? item.resources.join(", ") : "";
        const action = str(item.action) ?? "";
        const text = str(item.message) ?? (resources !== "" ? `${action}: ${resources}` : action);
        const input = [];
        const args = item.metadata && typeof item.metadata === "object" ? item.metadata.input : null;
        if (args && typeof args === "object" && !Array.isArray(args)) {
            for (const k of Object.keys(args)) {
                const v = args[k];
                input.push(`${k}: ${typeof v === "string" ? v : String(v)}`);
            }
            input.sort();
        }
        return { kind: "permission", id: item.id, sessionId: item.sessionID, text, input };
    }

    // A pending form, as Rune's dock reads it (`parse_form`): its shown fields, each a short
    // header (`title`) over the question (`description`), with its options.
    function questionOf(item) {
        if (str(item.id) == null || (item.state && typeof item.state === "object" && item.state.status != null && item.state.status !== "pending")) {
            return null;
        }
        const fields = [];
        for (const f of Array.isArray(item.fields) ? item.fields : []) {
            if (f == null || typeof f !== "object" || f.hidden === true || f.type === "external" || str(f.key) == null) {
                continue;
            }
            const options = [];
            for (const o of Array.isArray(f.options) ? f.options : []) {
                if (o && typeof o === "object" && (str(o.value) || str(o.label))) {
                    const value = str(o.value) ?? str(o.label);
                    options.push({ value, label: str(o.label) ?? value, description: str(o.description) ?? undefined });
                } else if (typeof o === "string") {
                    options.push({ value: o, label: o });
                }
            }
            let kind = "text";
            if (f.type === "boolean") {
                kind = "boolean";
            } else if (f.type === "number" || f.type === "integer") {
                kind = "number";
            } else if (f.type === "multiselect") {
                kind = "multi";
            }
            fields.push({
                key: f.key,
                title: str(f.title) ?? "",
                description: str(f.description) ?? "",
                kind,
                options,
                custom: f.custom === true,
                required: f.required === true,
            });
        }
        const first = fields[0];
        const text = first ? (first.description !== "" ? first.description : first.title) : str(item.title) ?? "";
        return { kind: "question", id: item.id, sessionId: item.sessionID, title: str(item.title) ?? "", text, fields };
    }

    async function readOnce() {
        const at = System.Now();
        const json = await get(`/api/session?limit=${READ_LIMIT}&order=desc&archived=false`);
        if (!json || !Array.isArray(json.data)) {
            return;
        }
        const reads = {};
        const parents = {};
        const ids = {};
        let cutoff = Infinity;
        for (const s of json.data) {
            if (s && typeof s === "object" && typeof s.id === "string") {
                const t = s.time && typeof s.time === "object" ? s.time : {};
                ids[s.id] = true;
                cutoff = Math.min(cutoff, num(t.updated) ?? cutoff);
                reads[s.id] = { idle: num(t.idle), viewed: num(t.viewed), busy: num(t.busy) };
                if (typeof s.parentID === "string") {
                    parents[s.id] = s.parentID;
                }
            }
        }
        extra.reads = reads;
        extra.live = { ids, at, complete: json.data.length < READ_LIMIT, cutoff: cutoff === Infinity ? 0 : cutoff };
        recompute();

        // Project logos are read once per server, not on every burst of session events.
        for (const server of sessionServers()) {
            await readProjects(server);
        }

        // Up a session's parents to its family's root.
        function rootOf(id) {
            let cur = id;
            for (let i = 0; i < 32; i++) {
                let parent = parents[cur];
                if (parent == null) {
                    const s = Sessions.Get(cur);
                    parent = s ? s.parentId : undefined;
                }
                if (parent == null) {
                    return cur;
                }
                cur = parent;
            }
            return cur;
        }

        // The folders to ask for pending questions and permissions: every folder a recent root
        // session of the app's own server works in, newest first, and any the app already knows
        // has a session waiting.
        const blocked = {};
        const dirs = [];
        const seen = {};
        function want(dir) {
            if (typeof dir === "string" && dir !== "" && !seen[dir] && dirs.length < MAX_DIRS) {
                seen[dir] = true;
                dirs.push(dir);
            }
        }
        for (const e of sections.needs) {
            if (e.session.serverId === "local") {
                want(e.session.directory);
            }
        }
        for (const s of json.data) {
            if (s && typeof s === "object" && s.parentID == null && s.location && typeof s.location === "object") {
                want(s.location.directory);
            }
        }
        // Every folder at once: one at a time, a read takes seconds and Blocked lags behind.
        let left = dirs.length;
        for (const dir of dirs) {
            task.spawn(async () => {
                try {
                    const perms = await get("/api/permission/request" + location(dir));
                    if (perms && Array.isArray(perms.data)) {
                        for (const item of perms.data) {
                            if (item && typeof item === "object" && typeof item.sessionID === "string") {
                                const root = rootOf(item.sessionID);
                                if (!replied[item.id]) {
                                    blocked[root] = blocked[root] ?? permissionOf(item);
                                }
                            }
                        }
                    }
                    const forms = await get("/api/form" + location(dir));
                    if (forms && Array.isArray(forms.data)) {
                        for (const item of forms.data) {
                            if (item && typeof item === "object" && typeof item.sessionID === "string") {
                                const root = rootOf(item.sessionID);
                                if (!replied[item.id]) {
                                    blocked[root] = blocked[root] ?? questionOf(item);
                                }
                            }
                        }
                    }
                } catch {
                    // One folder's failure leaves the rest of the inbox alone.
                }
                left--;
            });
        }
        while (left > 0) {
            await task.wait(0.02);
        }
        extra.blocked = blocked;
        recompute();
    }

    // One read at a time: a read asked for while one runs runs once more after it.
    let reading = "idle";
    function read() {
        if (reading !== "idle") {
            reading = "again";
            return;
        }
        reading = "running";
        task.spawn(async () => {
            while (true) {
                reading = "running";
                try {
                    await readOnce();
                } catch {
                    // A failed read leaves the last good inbox on screen.
                }
                if (reading !== "again") {
                    break;
                }
            }
            reading = "idle";
            recompute(true);
        });
    }

    // A burst of the server's events reads once, `SETTLE` after the first.
    let settling = false;
    function readSoon() {
        if (settling) {
            return;
        }
        settling = true;
        task.delay(SETTLE, () => {
            settling = false;
            read();
        });
    }
    for (const prefix of EVENTS) {
        Server.OnEvent(prefix).Connect((event) => {
            if (event.serverId === "local") {
                readSoon();
            }
        });
    }

    // The inbox dialog.

    // While the dialog shows, its ages tick.
    let ticking = false;
    function tick() {
        if (ticking) {
            return;
        }
        ticking = true;
        task.spawn(async () => {
            let since = 0;
            while (true) {
                await task.wait(1);
                if (!Dialog.IsOpen(DIALOG)) {
                    break;
                }
                since++;
                // Every second while a run under a minute old shows its seconds, else every 20.
                let fresh = false;
                const now = System.Now();
                for (const e of sections.working) {
                    if (now - e.since < 60000) {
                        fresh = true;
                        break;
                    }
                }
                if (fresh || since >= 20) {
                    since = 0;
                    changed.Fire();
                }
            }
            ticking = false;
        });
    }

    function toggle() {
        if (Dialog.IsOpen(DIALOG)) {
            clearReply();
            Dialog.Close();
            return;
        }
        clearReply();
        filter.SetText("");
        recompute(true);
        Dialog.Open(DIALOG);
        read();
        tick();
        focusOnly(filter);
    }

    function open(e) {
        clearReply();
        Tabs.Open({ server: e.session.serverId, sessionId: e.session.id });
        Dialog.Close();
    }

    function query() {
        return filter.Text().toLowerCase().replace(/^\s+/, "");
    }

    // The rows the filter leaves, in order. Recent is capped as it is in the view.
    function visible() {
        const q = query();
        const out = [];
        function add(entries, limit) {
            let n = 0;
            for (const e of entries) {
                if (model.matches(e, q)) {
                    out.push(e);
                    n++;
                    if (limit && n >= limit) {
                        break;
                    }
                }
            }
        }
        add(sections.needs, 0);
        add(sections.working, 0);
        add(sections.recent, model.RECENT_LIMIT);
        return out;
    }

    // The first card the filter leaves, for Enter.
    function first() {
        return visible()[0] ?? null;
    }

    filter.Changed.Connect(() => {
        changed.Fire();
    });
    // ↓ from Search to the first row, ↑ to the last; from there the
    // list's focus group moves between rows.
    function focusRow(e) {
        Layout.Focus(`row-${view.key(e)}`);
    }
    filter.KeyPressed.Connect((name) => {
        const rows = visible();
        const e = name === "ArrowDown" ? rows[0] : name === "ArrowUp" ? rows[rows.length - 1] : null;
        if (e) {
            focusRow(e);
        }
    });
    filter.Submitted.Connect(() => {
        const e = first();
        if (e) {
            open(e);
        }
    });

    // Replying from the reply card, as Rune's own dock replies (`opencode-kit` `reply_form`,
    // `reply_permission`, `cancel_form`).

    // Picks so far, and the question showing, by form id.
    const drafts = {};
    const tabs = {};

    function tabOf(b) {
        return clamp(tabs[b.id] ?? 1, 1, Math.max(1, b.fields.length));
    }

    function setTab(b, tab) {
        tabs[b.id] = clamp(tab, 1, Math.max(1, b.fields.length));
        changed.Fire();
    }

    // The answer field of question `f`: one per question that takes typing, in order.
    function typedIndex(b, f) {
        let i = 0;
        for (const g of b.fields) {
            if (reply.typable(g)) {
                i++;
            }
            if (g === f) {
                return i;
            }
        }
        return i;
    }
    let sending = { kind: "idle" };
    let attempts = 0;

    // The typed answers of form `b`'s questions, from the fields, in order.
    function draftOf(b) {
        let draft = drafts[b.id];
        if (draft == null) {
            draft = reply.emptyDraft();
            drafts[b.id] = draft;
        }
        let i = 0;
        for (const f of b.fields) {
            if (reply.typable(f)) {
                i++;
                const field = answers[i - 1];
                draft.typed[f.key] = field ? field.Text() : undefined;
            }
        }
        return draft;
    }

    async function send(id, choice, method, path, body) {
        if (sending.kind === "sending") {
            return;
        }
        attempts++;
        const attempt = attempts;
        sending = { kind: "sending", id, choice, attempt };
        changed.Fire();
        const res = await Server.RequestAsync(method, "local:" + path, body);
        if (sending.kind !== "sending" || sending.attempt !== attempt) {
            return;
        }
        sending = { kind: "idle" };
        if (res.ok) {
            delete drafts[id];
            delete tabs[id];
            const current = replying();
            if (current && current.blocked && current.blocked.id === id) {
                clearReply();
                if (Dialog.IsOpen(DIALOG)) {
                    focusOnly(filter);
                }
            }
            // It's answered: out of Blocked now, not after the next read.
            replied[id] = System.Now();
            task.delay(30, () => {
                delete replied[id];
            });
            for (const root of Object.keys(extra.blocked)) {
                if (extra.blocked[root] && extra.blocked[root].id === id) {
                    delete extra.blocked[root];
                }
            }
            recompute(true);
            read();
        } else {
            Toast.Show({
                title: I18n.T("reply.failed"),
                description: res.error ?? `HTTP ${res.status}`,
                variant: "error",
            });
        }
        changed.Fire();
    }

    function formPath(b) {
        return `/api/session/${Server.EncodeUri(b.sessionId)}/form/${Server.EncodeUri(b.id)}`;
    }

    function submit(b) {
        const answer = reply.answer(b.fields, draftOf(b));
        if (answer) {
            task.spawn(() => send(b.id, "submit", "POST", formPath(b) + "/reply", { answer }));
        }
    }

    // Defined with the keyboard's card handling below: the question moved on, so its answers take
    // the keyboard if it was in the card.
    let followCard = () => {};

    function pick(b, f, value) {
        if (sending.kind === "sending") {
            return;
        }
        if (reply.instant(b)) {
            const answer = {};
            answer[f.key] = f.kind === "boolean" ? value === "true" : value;
            drafts[b.id] = drafts[b.id] ?? reply.emptyDraft();
            reply.pick(drafts[b.id], f, value);
            task.spawn(() => send(b.id, `${f.key}=${value}`, "POST", formPath(b) + "/reply", { answer }));
            return;
        }
        const draft = drafts[b.id] ?? reply.emptyDraft();
        drafts[b.id] = draft;
        reply.pick(draft, f, value);
        // One answer to pick: on to the next question, as Rune's dock goes on.
        if (f.kind !== "multi" && tabOf(b) < b.fields.length) {
            tabs[b.id] = tabOf(b) + 1;
            followCard(b);
        }
        changed.Fire();
    }

    function advance(b) {
        if (tabOf(b) < b.fields.length) {
            setTab(b, tabOf(b) + 1);
            followCard(b);
        } else {
            submit(b);
        }
    }

    function answered(b, f) {
        const draft = draftOf(b);
        const typed = draft.typed[f.key];
        return (draft.picks[f.key] ?? []).length > 0 || (typed != null && /\S/.test(typed));
    }

    // The card shows exactly one form, so Enter in any of its fields submits it when it's answered.
    function shownQuestion() {
        const e = replying();
        const b = e ? e.blocked : null;
        return b && b.kind === "question" ? b : null;
    }
    for (const field of answers) {
        field.Changed.Connect(() => {
            changed.Fire();
        });
        field.Submitted.Connect(() => {
            const b = shownQuestion();
            if (b) {
                advance(b);
            }
        });
    }

    // The keyboard in the reply card: ← on a blocked row opens its card and moves in, to its answers
    // (or its answer field, or Allow once); Escape or → goes back to the row. While it's in, the card
    // follows the questions: the next one's answers take the keyboard.
    function focusCard(e) {
        const b = e.blocked;
        task.delay(0.05, () => {
            if (!Dialog.IsOpen(DIALOG) || replyingKey !== view.key(e)) {
                return;
            }
            if (b && b.kind === "permission") {
                Layout.Focus("perm-once");
            } else if (b && b.kind === "question") {
                const f = b.fields[tabOf(b) - 1];
                if (f && reply.options(f, I18n).length > 0) {
                    Layout.Focus("ans-options");
                } else if (f && reply.typable(f)) {
                    focusOnly(answers[typedIndex(b, f) - 1]);
                } else {
                    Layout.Focus("inbox-reply-back");
                }
            } else {
                Layout.Focus("inbox-reply-back");
            }
        });
    }
    function enterCard(e) {
        clearReply();
        filter.Blur();
        replyingKey = view.key(e);
        changed.Fire();
        focusCard(e);
    }
    function leaveCard(e) {
        clearReply();
        task.delay(0.05, () => {
            if (Dialog.IsOpen(DIALOG) && replyingKey == null) {
                focusRow(e);
            }
        });
    }
    // The question moved on (a pick, Next, a step): its answers take the keyboard if it was in.
    followCard = function (b) {
        const e = replying();
        if (e && e.blocked && e.blocked.id === b.id) {
            focusCard(e);
        }
    };
    for (const field of answers) {
        field.KeyPressed.Connect((name) => {
            if (name === "Escape") {
                const e = replying();
                if (e) {
                    leaveCard(e);
                }
            }
        });
    }

    ctx.AddDialog({
        id: DIALOG,
        title: I18n.T("inbox"),
        size: "large",
        onDismiss: clearReply,
        render: (v, _props) => {
            const current = Sessions.Routed();
            const entry = replying();
            const narrow = Layout.Narrow();
            const q = query();
            const version = `${changed.Version()}:${iconsVersion}:${current ? current.id : ""}:${q}:${narrow}:${Theme.Current().id}:${Theme.IsDark()}:${I18n.Locale().id}`;
            return v.Memo("inbox", version, () =>
                view.render(v, {
                    I18n,
                    sections,
                    projectIcons,
                    now: System.Now(),
                    query: q,
                    search: filter,
                    narrow,
                    replying: entry,
                    open,
                    answers,
                    tab: tabOf,
                    setTab,
                    advance,
                    answered,
                    typedIndex,
                    focusAnswer: focusOnly,
                    enterCard,
                    leaveCard,
                    draft: draftOf,
                    answer: (b) => reply.answer(b.fields, draftOf(b)),
                    sending,
                    pick,
                    submit,
                    decide: (b, decision) => {
                        task.spawn(() =>
                            send(b.id, decision, "POST", `/api/session/${Server.EncodeUri(b.sessionId)}/permission/${Server.EncodeUri(b.id)}/reply`, {
                                decision,
                            })
                        );
                    },
                })
            );
        },
    });

    ctx.AddCommand({
        id: "toggle",
        title: I18n.T("command.toggle"),
        description: I18n.T("command.toggle.description"),
        keywords: "inbox blocked attention working recent unread sessions",
        bind: "mod+l",
        run: toggle,
    });

    ctx.AddCommand({
        id: "button",
        title: I18n.T("command.button"),
        description: I18n.T("command.button.description"),
        keywords: "inbox button header show hide widget tabs",
        run: () => {
            const hide = !buttonHidden.Get();
            buttonHidden.Set(hide);
            Toast.Info(I18n.T(hide ? "button.hidden" : "button.shown"), hide ? I18n.T("button.hidden.description") : undefined);
        },
    });

    // The header button's visibility also lives on the native Settings page, bound to the same
    // store as the palette command above, so both surfaces stay in sync through its Changed signal.
    ctx.AddSettingsPage({
        id: "inbox-pill",
        icon: "inbox",
        title: I18n.T("settings.title"),
        description: I18n.T("settings.description"),
        entries: [
            { id: "inbox-hide-button", title: I18n.T("settings.hideButton"), description: I18n.T("settings.hideButton.description"), keywords: "header button widget hide show inbox" },
        ],
        render: (v) => v.Memo("settings", `${buttonHidden.Version()}:${I18n.Locale().id}`, () =>
            view.settings(v, { I18n, hidden: buttonHidden.Get(), setHidden: (hide) => buttonHidden.Set(hide) })
        ),
    });

    // The trigger is a native session-header button, so it sits with the context usage and the
    // panel controls at the header's trailing end. The host's own styling makes it match those
    // widgets; it draws nothing while a dialog is open or the user hid it from the palette.
    ctx.AddSlot({
        id: "trigger",
        at: "session.header",
        order: 20,
        render: (v, _props) => {
            if (Dialog.AnyOpen() || buttonHidden.Get()) {
                return null;
            }
            const needs = sections.needs.length;
            const working = sections.working.length;
            const version = `${needs}:${working}:${digest}:${Theme.Current().id}:${Theme.IsDark()}`;
            return v.Memo("inbox-header", version, () => {
                const label = I18n.T("pill.title", { count: needs, working });
                const children = [ui.icon(needs > 0 ? "inbox-dot" : "inbox", { size: 16, color: needs > 0 ? "accent" : "icon-weak" })];
                if (needs > 0) {
                    children.push(
                        ui.metric({
                            value: needs,
                            text: I18n.Number(needs, { notation: "compact" }),
                            tabular: true,
                            size: 13,
                            weight: "regular",
                            lineHeight: 20,
                            tracking: -0.04,
                            color: "text-faint",
                        })
                    );
                }
                return ui.row({}, [
                    ui.row(
                        {
                            key: "inbox-trigger",
                            role: "button",
                            h: 28,
                            px: 6,
                            gap: 6,
                            align: "center",
                            radius: 6,
                            hover: "surface-hover",
                            press: "surface-press",
                            hoverTransition: "instant",
                            label,
                            help: I18n.T("inbox"),
                            onPress: v.Handler(toggle),
                        },
                        children
                    ),
                ]);
            });
        },
    });

    // Shown or hidden from the palette (or another window): the header keeps or frees its room.
    buttonHidden.Changed.Connect(() => {
        changed.Fire();
    });

    task.defer(() => {
        recompute(true);
        read();
    });
});