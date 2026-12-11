// Run with: node --test plugins-rune/activity/view.test.js
// A headless Rune host for the view alone: @opencode/ui builders become plain nodes, so a row's
// mark can be read from the tree (an image node for a project logo, a letter box otherwise).
// Nothing here touches the running Rune app.
const test = require("node:test");
const assert = require("node:assert/strict");
const Module = require("node:module");

const ui = new Proxy(
    {},
    {
        get: (built, name) => {
            if (name === "then") return undefined;
            if (!(name in built)) built[name] = (...args) => ({ kind: String(name), args });
            return built[name];
        },
    }
);

const load = Module._load;
Module._load = function (request) {
    if (request === "@opencode/ui") return ui;
    return load.apply(this, arguments);
};
const view = require("./view.js");
const model = require("./model.js");
Module._load = load;

function walk(value, visit) {
    if (!value) return;
    if (Array.isArray(value)) {
        for (const item of value) walk(item, visit);
        return;
    }
    if (typeof value !== "object") return;
    if (value.kind !== undefined) {
        visit(value);
        for (const arg of value.args) walk(arg, visit);
        return;
    }
    for (const item of Object.values(value)) {
        if (Array.isArray(item) || (item && typeof item === "object" && item.kind !== undefined)) walk(item, visit);
    }
}

function collect(tree, match) {
    const out = [];
    walk(tree, (node) => {
        if (match(node)) out.push(node);
    });
    return out;
}

function props(node) {
    return (node && node.args && node.args[0]) || {};
}

// The map readProjects builds: every known project root has an entry, its logo or "" when it has
// none. ~/Projects is a project of its own with a logo, so a row under it must not borrow that logo
// unless ~/Projects itself is the row's nearest known project.
const SERVER = "local";
const PARENT_LOGO = "data:image/svg+xml;base64,TE9HTw==";
const projectIcons = {
    [model.iconKey(SERVER, "proj-agent")]: "",
    [model.dirKey(SERVER, "/home/fazuh/Projects/agent")]: "",
    [model.dirKey(SERVER, "/home/fazuh/Projects")]: PARENT_LOGO,
    [model.dirKey(SERVER, "/home/fazuh/Projects/quartz")]: "data:quartz",
    [model.iconKey(SERVER, "proj-line")]: "data:line-icon",
    [model.iconKey(SERVER, "proj-labops")]: "",
};

function entry(id, title, directory, projectId) {
    return {
        session: { serverId: SERVER, id, title, directory, projectId: projectId ?? null },
        status: "idle",
        since: NOW - 60000,
        unread: false,
    };
}

const NOW = 1000000000;
const entries = [
    // Known project, no logo: the folder initial, not the parent folder's logo.
    entry("ses_agent", "agent work", "/home/fazuh/Projects/agent", "proj-agent"),
    // No project id, in a subfolder of a project with a logo: that project's logo.
    entry("ses_quartz", "quartz work", "/home/fazuh/Projects/quartz/src/deep", null),
    // No project id, in a subfolder of a known project with no logo: the walk stops at that root.
    entry("ses_agent_sub", "agent sub work", "/home/fazuh/Projects/agent/sub", null),
    // Project id with a logo, in a directory no project owns: the logo by id.
    entry("ses_line", "line work", "/elsewhere/LINE", "proj-line"),
    // Nothing known anywhere: the folder initial.
    entry("ses_nowhere", "nowhere work", "/tmp/nowhere", "proj-unknown"),
    // Known project, no logo, in a worktree directory: the initial, not the parent folder's logo.
    entry("ses_labops", "labops work", "/home/fazuh/Projects/lab-ops-c4", "proj-labops"),
];

function render() {
    const env = {
        I18n: { T: (key, vars) => (vars && vars.count != null ? key + ":" + vars.count : key) },
        sections: { needs: [], working: [], recent: entries },
        projectIcons,
        now: NOW,
        query: "",
        search: { Focused: () => false },
        narrow: false,
        replying: null,
    };
    return view.render({ Handler: (run) => run }, env);
}

// A row's mark: its logo image's src, or the letter its folder initial box shows.
function markOf(tree, id) {
    const row = collect(tree, (node) => node.kind === "frame" && props(node).key === `row-${SERVER}:${id}`)[0];
    assert.ok(row, `row ${id} renders`);
    const image = collect(row, (node) => node.kind === "image")[0];
    if (image) {
        return props(image).src;
    }
    const letter = collect(row, (node) => node.kind === "text" && typeof node.args[0] === "string" && node.args[0].length === 1)[0];
    return letter ? letter.args[0] : null;
}

test("a known project with no logo shows its folder initial, not a parent folder's logo", () => {
    const tree = render();
    assert.equal(markOf(tree, "ses_agent"), "A");
    assert.equal(markOf(tree, "ses_agent_sub"), "S");
    assert.equal(markOf(tree, "ses_labops"), "L");
});

test("a project logo still shows by project id and by nearest project directory", () => {
    const tree = render();
    assert.equal(markOf(tree, "ses_line"), "data:line-icon");
    assert.equal(markOf(tree, "ses_quartz"), "data:quartz");
});

test("an unknown session keeps its folder initial", () => {
    const tree = render();
    assert.equal(markOf(tree, "ses_nowhere"), "N");
    const srcs = collect(tree, (node) => node.kind === "image").map((node) => props(node).src);
    assert.deepEqual(srcs, ["data:quartz", "data:line-icon"], "no row borrows the parent folder's logo");
});

test("settings page row reflects the hidden flag and writes through onChange", () => {
    const writes = [];
    const env = {
        I18n: { T: (key) => key },
        hidden: true,
        setHidden: (hide) => writes.push(hide),
    };
    const tree = view.settings({ Handler: (run) => run }, env);
    const row = collect(tree, (node) => node.kind === "settingsRow")[0];
    assert.ok(row, "the settings row renders");
    assert.equal(props(row).id, "inbox-hide-button");
    const toggle = collect(tree, (node) => node.kind === "switch")[0];
    assert.ok(toggle, "the hide switch renders");
    assert.equal(props(toggle).checked, true);
    props(toggle).onChange({ checked: false });
    assert.deepEqual(writes, [false]);
});
