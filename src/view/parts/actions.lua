-- What the page does: start from what the program says, open, show, save and close files, and stay
-- in step with the program. Each function is what one command or one click asks for; the commands,
-- the keys and the pointer all come here (through `kit.act`, where the other parts find them).

local kit = require("../lib/kit")
local text = require("../lib/text")
local repos = require("../lib/repos")
local docs = require("./docs")
local marks = require("./changes")
local compare = require("./compare")
local pictures = require("./pictures")
local uploads = require("./uploads")

local b, S, act = kit.b, kit.S, kit.act
local json = b.json

local actions = {}

local RECENT_KEPT = 50

-- --- The keyboard --------------------------------------------------------------------------------

-- The keyboard goes to the file shown, or to the page's own keys where none is.
function act.focus_editor()
	S.focus = "editor"
	S.drawer = false
	local doc = docs.active()
	if doc then
		S.field = doc.id
		b.focus(doc.id)
	else
		S.field = nil
		b.focus()
	end
end

-- Where the keyboard goes back to when what was over the page goes.
function act.regain()
	if S.overlay ~= nil or S.handing_off ~= nil then
		return
	end
	if S.focus == "sidebar" then
		act.focus_sidebar(S.sidebar)
	else
		act.focus_editor()
	end
end

-- --- Tabs ------------------------------------------------------------------------------------------

local function remember(path)
	S.recent = text.without(S.recent, path)
	table.insert(S.recent, 1, path)
	while #S.recent > RECENT_KEPT do
		table.remove(S.recent)
	end
end

-- Shows a file: its tab (made after the one shown where it has none), its text (read where it is
-- not yet), the caret where `options` says (`line`, `column`, `select` = { line =, from =, to = }
-- in characters of the line), and the keyboard in it where `options.focus`.
function act.open_file(path, options)
	options = options or {}
	if S.layout == "narrow" and S.drawer then
		options.focus = true
	end
	local tab = docs.tab_of(path)
	if not tab then
		tab = { path = path, status = "loading" }
		local coming = uploads.of(path)
		if coming and coming.image and coming.state ~= "asking" and coming.state ~= "done" then
			-- A picture on its way into the project is shown from the file the person gave.
			tab.status, tab.upload = "picture", coming
		end
		local at = text.index_of(S.tabs, docs.tab_of(S.active)) or #S.tabs
		table.insert(S.tabs, at + 1, tab)
	end
	local before = docs.tab_of(S.active)
	if before and before ~= tab and S.settings.autoSave then
		act.save_quietly(before)
	end
	S.active = path
	remember(path)
	if S.focus ~= "sidebar" and string.sub(path, 1, 1) ~= "/" then
		act.reveal(path)
	end
	if S.layout == "narrow" then
		S.drawer = false
	end
	if options.focus then
		S.focus = "editor"
	end
	local wanted = options.line ~= nil or options.select ~= nil
	local arrive = nil
	if wanted then
		arrive = { line = options.line, column = options.column, select = options.select }
	end
	local doc = tab.doc
	if not doc and tab.status ~= "unopenable" and tab.status ~= "picture" and not tab.asking then
		-- The file as text, or as the placeholder of a file that is not.
		local function as_file()
			if not arrive and S.places[path] then
				arrive = { place = S.places[path] }
			end
			local size = act.size_of(path)
			docs.open(tab, arrive, size)
		end
		if pictures.named(path) and not tab.plain then
			-- A picture, where the program finds it one; else the file as any other.
			pictures.open(tab, function()
				tab.plain = true
				as_file()
			end)
		else
			as_file()
		end
	elseif doc and arrive then
		if doc.loaded then
			doc.arrive = arrive
			-- As if it had just come in: the caret goes there now.
			docs.arrive_now(doc)
		else
			doc.arrive = arrive
		end
	end
	if S.focus == "editor" and S.overlay == nil then
		act.focus_editor()
	end
	act.keep_tabs()
	b.redraw()
end

-- The tab of `path` in front; the keyboard in it where `focus`.
function act.activate(path, focus)
	if not docs.tab_of(path) then
		return
	end
	if S.active == path then
		if focus ~= false then
			act.focus_editor()
		end
		return
	end
	act.open_file(path, { focus = focus ~= false })
end

-- The tab `step` places from the one in front, around the ends.
function act.cycle_tab(step)
	local count = #S.tabs
	if count == 0 then
		return
	end
	local at = text.index_of(S.tabs, docs.tab_of(S.active)) or 1
	act.activate(S.tabs[(at - 1 + step) % count + 1].path)
end

function act.move_tab(step)
	local at = text.index_of(S.tabs, docs.tab_of(S.active))
	if not at then
		return
	end
	local to = at + step
	if to < 1 or to > #S.tabs then
		return
	end
	local tab = table.remove(S.tabs, at)
	table.insert(S.tabs, to, tab)
	act.keep_tabs()
	b.redraw()
end

-- Puts the tab of `path` before (or after, `after`) the tab of `target`: a tab dragged.
function act.drop_tab(path, target, after)
	local tab = docs.tab_of(path)
	local onto = docs.tab_of(target)
	if not tab or not onto or tab == onto then
		return
	end
	table.remove(S.tabs, text.index_of(S.tabs, tab))
	local at = text.index_of(S.tabs, onto)
	table.insert(S.tabs, after and at + 1 or at, tab)
	act.keep_tabs()
	b.redraw()
end

local recently_closed = {}

-- The tab is gone: the one seen last before it comes to the front.
local function drop_tab(tab)
	pictures.closed(tab)
	local at = text.index_of(S.tabs, tab)
	if at then
		table.remove(S.tabs, at)
	end
	S.places[tab.path] = nil
	S.preview = text.without(S.preview, tab.path)
	if S.active == tab.path then
		local next_path = nil
		for _, path in S.recent do
			if path ~= tab.path and docs.tab_of(path) then
				next_path = path
				break
			end
		end
		if not next_path and S.tabs[1] then
			next_path = S.tabs[1].path
		end
		S.active = nil
		if next_path then
			act.open_file(next_path, { focus = S.focus == "editor" })
		else
			act.focus_editor()
		end
	end
	-- Opened on files, as $EDITOR is: the last one closed is the end of the edit.
	if #S.tabs == 0 and S.boot and S.boot.closeQuits then
		act.end_view(false)
	end
	act.keep_tabs()
	b.redraw()
end

-- Closes a tab, asking first when its file has changes that are not saved. `done(closed)`.
function act.close_tab(path, done)
	local tab = docs.tab_of(path)
	local function finish(closed)
		if closed then
			recently_closed = text.without(recently_closed, path)
			table.insert(recently_closed, 1, path)
		end
		if done then
			done(closed)
		end
	end
	if not tab then
		finish(true)
		return
	end
	local function close(discard)
		docs.close(tab, discard, function(ok)
			if ok then
				drop_tab(tab)
			end
			finish(ok)
		end)
	end
	local function decide()
		if not (tab.info and tab.info.dirty) then
			close(false)
			return
		end
		act.ask({
			title = "Save the changes to " .. text.basename(path) .. "?",
			message = "They are lost if the file closes without saving.",
			actions = {
				{ id = "save", label = "Save", primary = true },
				{ id = "discard", label = "Don’t Save", danger = true },
				{ id = "cancel", label = "Cancel" },
			},
		}, function(chosen)
			if chosen == "save" then
				docs.save(tab, false, function(saved)
					if saved then
						close(false)
					else
						finish(false)
					end
				end)
			elseif chosen == "discard" then
				close(true)
			else
				finish(false)
			end
		end)
	end
	if tab.doc and tab.doc.loaded then
		docs.flush(tab.doc, decide)
	else
		decide()
	end
end

-- Closes every tab but `keep` (nil: all), one after another, stopping where one is not closed.
function act.close_others(keep)
	local paths = {}
	for _, tab in S.tabs do
		if tab.path ~= keep then
			paths[#paths + 1] = tab.path
		end
	end
	local function next_one(index)
		if index > #paths then
			return
		end
		act.close_tab(paths[index], function(closed)
			if closed then
				next_one(index + 1)
			end
		end)
	end
	next_one(1)
end

function act.reopen_closed()
	local path = table.remove(recently_closed, 1)
	if path then
		act.open_file(path, { focus = true })
	end
end

function act.can_reopen()
	return #recently_closed > 0
end

-- --- Saving ------------------------------------------------------------------------------------------

function act.save(path, done)
	local tab = docs.tab_of(path or S.active)
	if not tab then
		if done then
			done(false)
		end
		return
	end
	if tab.compare and tab.info and tab.info.missing then
		-- Shown beside the commit that has it, a file that is not on disk is not made by saving.
		kit.toast(text.basename(tab.path) .. " is not on disk: there is nothing to save", "info", 2.4)
		if done then
			done(false)
		end
		return
	end
	docs.save(tab, false, done)
end

-- Saves where something is not saved, saying nothing where all is well (another tab, the shell).
function act.save_quietly(tab)
	if tab.info and tab.info.dirty and tab.doc and tab.doc.loaded then
		docs.save(tab, false)
	end
end

-- Saves every file with changes; `done(all)`.
function act.save_all(done)
	docs.flush_all(function()
		local dirty = {}
		for _, tab in S.tabs do
			if tab.info and tab.info.dirty then
				dirty[#dirty + 1] = tab
			end
		end
		local all = true
		local function next_one(index)
			if index > #dirty then
				if done then
					done(all)
				end
				return
			end
			docs.save(dirty[index], false, function(saved)
				all = all and saved
				next_one(index + 1)
			end)
		end
		next_one(1)
	end)
end

-- Reads the file again from disk; asks first when that drops changes.
function act.revert(path, confirm)
	local tab = docs.tab_of(path or S.active)
	if not (tab and tab.doc) then
		return
	end
	local function revert()
		docs.buffer(tab, "revert")
	end
	if confirm ~= false and tab.info and tab.info.dirty then
		act.ask({
			title = "Drop the changes to " .. text.basename(tab.path) .. "?",
			message = "The file is read again from disk, as it was last saved.",
			actions = {
				{ id = "revert", label = "Drop Changes", danger = true },
				{ id = "cancel", label = "Cancel", primary = true },
			},
		}, function(chosen)
			if chosen == "revert" then
				revert()
			end
		end)
	else
		revert()
	end
end

-- Keeps the buffer's changes over a file that changed on disk.
function act.keep_mine(path)
	local tab = docs.tab_of(path)
	if tab then
		docs.buffer(tab, "keep")
	end
end

-- Takes or drops the draft an earlier textpen left of this file.
function act.draft(path, take)
	local tab = docs.tab_of(path)
	if not tab then
		return
	end
	docs.buffer(tab, take and "restore" or "drop", function(ok)
		if ok and take then
			kit.toast("The unsaved changes to " .. text.basename(path) .. " are back", "ok")
		end
	end)
end

function act.set_eol(path, eol)
	local tab = docs.tab_of(path)
	if tab then
		docs.buffer(tab, eol)
	end
end

-- --- Small things ----------------------------------------------------------------------------------------

local MARKDOWN = { md = true, markdown = true, mdx = true }

function act.is_markdown(path)
	return MARKDOWN[text.extension(path)] == true
end

function act.toggle_preview(path)
	path = path or S.active
	if not path then
		return
	end
	if text.index_of(S.preview, path) then
		S.preview = text.without(S.preview, path)
	else
		S.preview[#S.preview + 1] = path
	end
	b.redraw()
end

-- The path on the pasteboard: as the project names it, or from the root of the machine.
function act.copy_path(path, absolute)
	local words = absolute and kit.whole_path(path) or path
	b.copy(words)
	kit.toast("Copied " .. words, "info", 2)
end

-- Whether the file of a tab is one the system can open: it is on the disk (a new file that was never saved
-- is not, nor one that was deleted, nor one on its way into the project).
function act.can_open_outside(path)
	local tab = docs.tab_of(path)
	return tab ~= nil and tab.status ~= "loading" and tab.upload == nil and not (tab.info and tab.info.missing)
end

-- The file in the application the system has for it, on the machine textpen runs on. Asked for as the key
-- or the command is handled: a file opens only for what the person did.
function act.open_outside(path)
	local whole = kit.whole_path(path)
	if whole then
		b.open({ file = whole }, { outside = true })
	end
end

-- A menu at the pointer for the host to show: `items` are { title, keys, run } (`keys` written as a
-- command's are: "ctrl+w", "f2", "shift+a") and "-" for a line; the one picked runs (`act.menu_pick`).
-- A line carries what it does (`run`), and the host tells the pick with the line of the menu the
-- person was shown, which is not always the one asked for last: a host shows one menu at a time.
function act.menu(items, at)
	local entries = {}
	for _, item in items do
		if item == "-" then
			entries[#entries + 1] = "-"
		else
			entries[#entries + 1] = { title = item[1], keys = item[2], enabled = item[4] ~= false, run = item[3] }
		end
	end
	b.menu({ at = { x = at.x, y = at.y }, entries = entries })
end

-- The pick of a line of a menu (`entry`: the table `act.menu` wrote for it, as the `menu` event has it).
function act.menu_pick(entry)
	if type(entry) == "table" and type(entry.run) == "function" then
		entry.run()
	end
end

-- --- Settings -----------------------------------------------------------------------------------------

local settings_timer = nil

-- Shows or hides the sidebar beside the editor: in a run that was opened on files only for the run,
-- otherwise as a setting that is kept.
function act.set_sidebar_shown(shown)
	if S.run_sidebar ~= nil then
		S.run_sidebar = shown
		b.redraw()
	else
		act.change_settings({ sidebar = shown })
	end
end

-- Changes the settings at once, and tells the program once the person stops changing them.
function act.change_settings(change)
	local settings = table.clone(S.settings)
	for key, value in change do
		settings[key] = value
	end
	S.settings = settings
	if change.diffDecorations ~= nil then
		marks.refresh_all()
	end
	if change.textSize ~= nil then
		b.text_size(settings.textSize)
	end
	if settings_timer then
		settings_timer:cancel()
	end
	settings_timer = kit.after(0.4, function()
		settings_timer = nil
		kit.call("settings", { settings = S.settings }, function(answer, err)
			if err then
				kit.toast("The settings were not kept: " .. err.message, "warn")
			end
			return nil
		end)
		return nil
	end)
	b.redraw()
end

-- --- Staying in step with the program --------------------------------------------------------------------

-- The view's state as the program keeps it for the next view and the next run (`UiState`).
local function ui_state()
	local tabs = setmetatable({}, json.array)
	for _, tab in S.tabs do
		tabs[#tabs + 1] = tab.path
	end
	for _, tab in S.tabs do
		local doc = tab.doc
		if doc and doc.loaded then
			S.places[tab.path] = docs.place(doc)
		end
	end
	local places = {}
	for path, place in S.places do
		if docs.tab_of(path) then
			places[path] = place
		end
	end
	local function list(values)
		local out = setmetatable({}, json.array)
		for _, value in values do
			out[#out + 1] = value
		end
		return out
	end
	return {
		tabs = tabs,
		active = S.active or json.null,
		expanded = list(S.expanded),
		places = places,
		recent = list(S.recent),
		preview = list(S.preview),
		changesTree = S.changes_tree,
	}
end

local last_ui = nil
local keeping = false
-- What is being told now, and whether the view has moved on from it while it is out.
local telling = nil
local stale = false
-- What waits for the telling that is out, to go on once the program has where the view is now.
local waiting = {}

-- Tells the program where the view is, where that is not what it was last told; `done()` after. While
-- a telling is out, where the view went since is told once that one is answered, and `done` waits for
-- it: what goes on after (the view's end, the hand-off of the terminal) finds the program told.
function act.keep_ui(done)
	local ui = ui_state()
	local said = json.encode(ui)
	if keeping then
		if said ~= telling then
			stale = true
		end
		if done then
			waiting[#waiting + 1] = done
		end
		return
	end
	if said == last_ui then
		if done then
			done()
		end
		return
	end
	keeping, telling, stale = true, said, false
	kit.call("ui", { ui = ui }, function(_, err)
		keeping, telling = false, nil
		if not err then
			last_ui = said
		end
		local held = waiting
		waiting = {}
		local go = #held > 0 and function()
			for _, each in held do
				each()
			end
		end or nil
		-- (Told again only for what waits on it once the view is ending: nothing else is said then.)
		if stale and not err and (go ~= nil or S.handing_off == nil) then
			stale = false
			act.keep_ui(go)
		else
			stale = false
			if go then
				go()
			end
		end
		-- Where the view is is not drawn: what asked to be told of it is the page's to show.
		if done or go then
			if done then
				done()
			end
			return nil
		end
		return false
	end)
end

-- Whether the page has what the program kept of it (`act.start`): before that it has no tabs to tell.
local synced = false
-- The tabs and the one in front, as they were last looked at.
local last_tabs = nil

-- Tells the program where the view is as soon as its tabs are not what they were: one opened, closed,
-- moved or brought to the front. The rest of where the view is (a caret, a place scrolled to) waits
-- for the clock (`start_sync`), since it changes with every key. A page that begins again over a
-- program that ran on (the terminal was started anew) has the tabs it is told then, so a tab opened a
-- moment before is among them.
function act.keep_tabs()
	if not synced or S.handing_off ~= nil then
		return
	end
	local paths = {}
	for _, tab in S.tabs do
		paths[#paths + 1] = tab.path
	end
	local now = table.concat(paths, "\n") .. "\n\n" .. (S.active or "")
	if now ~= last_tabs then
		last_tabs = now
		act.keep_ui()
	end
end

-- What the program says happens to the files (`changes`).
local function apply(changes)
	if changes.roots then
		S.roots = changes.roots
		local held = {}
		for _, root in S.roots do
			held[root] = S.repos[root]
		end
		S.repos = held
	end
	-- `git: null` is a repository gone or that cannot say, no `repo` that nothing changed in any. What it
	-- says as the topic starts is mostly what the page was told at the start: nothing is done again for it.
	local news = changes.roots ~= nil
	if changes.repo then
		local root, git = changes.repo.root, changes.repo.git
		local before = S.repos[root]
		if (git == nil) ~= (before == nil) or (git and json.encode(git) ~= json.encode(before)) then
			S.repos[root] = git
			news = true
		end
	end
	if news then
		S.git = repos.merged(S.roots, S.repos)
		-- What differs from git's index may have: asked again for the files open.
		marks.refresh_all()
		-- And what differs from the last commit, for the files shown beside it.
		compare.refresh_all()
	end
	if changes.handoffFailed then
		S.handing_off = nil
		kit.toast(changes.handoffFailed, "bad", 6)
	end
	for _, info in changes.buffers or {} do
		docs.changed(info)
	end
	for _, dir in changes.dirs or {} do
		if S.listings[dir] and act.list_dir then
			act.list_dir(dir)
		end
	end
	pictures.renew(changes.pictures or {})
end

-- A path of the machine as the project names it: from its root where it lies inside it, whole where it does not
-- (a file of another folder has its whole path for a tab's name, as the program names it). The dots of the
-- path are taken out first.
local function named(path)
	local parts = {}
	for _, piece in string.split(path, "/") do
		if piece == ".." then
			table.remove(parts)
		elseif piece ~= "." and piece ~= "" then
			parts[#parts + 1] = piece
		end
	end
	local whole = "/" .. table.concat(parts, "/")
	-- The root as it was given, then with its links followed: a terminal may hand the file by either.
	for _, root in { S.boot and S.boot.root or "", S.boot and S.boot.realRoot or "" } do
		if root == "/" then
			return string.sub(whole, 2)
		end
		if root ~= "" and text.starts(whole, root .. "/") then
			return string.sub(whole, #root + 2)
		end
	end
	return whole
end

-- What the terminal hands textpen while it runs (the topic `pencere.take`): a file the person opened from a link
-- in another pane is a tab of its own and in front, or the tab it already has, with the caret at the line and
-- column it names. A folder is not taken (`takes` says so), and what is not a file is left.
local function on_take(take)
	-- Not while the pane goes to a shell or textpen closes: the tab that opened now would be gone when
	-- the page comes back, its list of tabs having been kept already.
	if take.file == nil or S.handing_off ~= nil then
		return false
	end
	-- What is over the page goes first (a dialog is answered with nothing), so that the tab that comes
	-- in front is not changed under a palette that is about to act on the one that was.
	if S.overlay ~= nil then
		act.set_overlay(nil)
	end
	act.open_file(named(take.file), { line = take.line, column = take.column, focus = true })
	return true
end

local function start_sync()
	b.subscribe("pencere.take", {}, on_take)
	b.subscribe("changes", {}, function(changes)
		apply(changes)
		return true
	end)
	b.time.every(2, function()
		if S.handing_off == nil then
			act.keep_ui()
		end
	end)
	synced = true
end

-- --- Starting --------------------------------------------------------------------------------------------

function act.start(boot)
	local ui = boot.ui
	S.boot = boot
	S.settings = boot.settings
	-- The text size that was kept, said to the terminal.
	b.text_size(S.settings.textSize or 0)
	-- Opened on files, as $EDITOR is: the sidebar is not shown, and what is done to it is the run's.
	if boot.closeQuits == true then
		S.run_sidebar = false
	else
		S.run_sidebar = nil
	end
	S.roots = boot.roots
	for _, repo in boot.repos do
		S.repos[repo.root] = repo.git
	end
	S.git = repos.merged(S.roots, S.repos)
	S.expanded = ui.expanded or {}
	S.recent = ui.recent or {}
	S.places = ui.places or {}
	S.preview = ui.preview or {}
	S.changes_tree = ui.changesTree == true
	S.tabs = {}
	for _, path in ui.tabs or {} do
		local tab = { path = path, status = "loading" }
		for _, info in boot.buffers or {} do
			if info.path == path then
				tab.info = info
			end
		end
		S.tabs[#S.tabs + 1] = tab
	end
	-- A file the program holds changes of and that has no tab among those kept: one opened after the
	-- page last said where it was, before it began again. Its tab comes after the others, so that what
	-- is not saved is not out of sight.
	for _, info in boot.buffers or {} do
		if info.dirty and not docs.tab_of(info.path) then
			S.tabs[#S.tabs + 1] = { path = info.path, status = "loading", info = info }
		end
	end
	S.active = nil
	act.list_dir("")
	for _, dir in S.expanded do
		act.list_dir(dir)
	end
	-- The tab in front is opened again; the others come up as they are shown.
	local focus = boot.focus
	-- (With no tab kept, the one of a file with changes not saved is the one in front.)
	local active = focus and focus.path or ui.active or (ui.tabs and ui.tabs[1]) or (S.tabs[1] and S.tabs[1].path)
	if active then
		act.open_file(active, { line = focus and focus.line, column = focus and focus.column, focus = true })
	else
		S.focus = act.sidebar_docked() and "sidebar" or "editor"
		act.regain()
	end
	for _, problem in boot.problems or {} do
		kit.toast(problem, "warn", 6)
	end
	if boot.returned then
		local returned = boot.returned
		if returned.error then
			kit.toast("The shell did not start: " .. returned.error, "bad", 6)
		else
			local code = returned.exitCode
			kit.toast("Back from the shell" .. ((code ~= nil and code ~= 0) and (" (it ended with " .. code .. ")") or ""), "info")
		end
	end
	start_sync()
end

-- --- The pane -----------------------------------------------------------------------------------------------

-- Ends textpen: the page's state kept, what is not saved dropped first where the person asked to
-- quit without saving (else the program keeps it as drafts), then the program asked to end (`quit`):
-- a page of the kit has no close of its own, its view is the program's to end (docs/calls.md).
function act.end_view(discard)
	local function quit()
		kit.call("quit", {}, function(_, err)
			if err then
				S.handing_off = nil
				kit.toast(err.message, "bad", 8)
			end
			return nil
		end)
	end
	act.keep_ui(function()
		S.handing_off = "quit"
		act.set_overlay(nil)
		if not discard then
			quit()
			return
		end
		kit.call("discard", {}, function(_, err)
			if err then
				S.handing_off = nil
				kit.toast(err.message, "bad")
			else
				quit()
			end
			return nil
		end)
	end)
end

-- Ends textpen, asking first about files that are not saved (`tried`: saving them was tried).
function act.quit(tried)
	docs.flush_all(function()
		local dirty = {}
		for _, tab in S.tabs do
			if tab.info and tab.info.dirty then
				dirty[#dirty + 1] = tab
			end
		end
		if #dirty == 0 then
			act.end_view(false)
			return
		end
		-- Saving when a file is left saves it when textpen is left, too; what could not be saved is
		-- asked about.
		if S.settings.autoSave and not tried then
			act.save_all(function()
				act.quit(true)
			end)
			return
		end
		local names = {}
		for _, tab in dirty do
			names[#names + 1] = text.basename(tab.path)
		end
		act.ask({
			title = #dirty == 1 and ("Save the changes to " .. names[1] .. " before quitting?")
				or (#dirty .. " files have changes that are not saved"),
			message = #dirty > 1 and table.concat(names, ", ") or nil,
			actions = {
				{ id = "save", label = #dirty == 1 and "Save and Quit" or "Save All and Quit", primary = true },
				{ id = "discard", label = "Quit Without Saving", danger = true },
				{ id = "cancel", label = "Cancel" },
			},
		}, function(chosen)
			if chosen == "save" then
				act.save_all(function(all)
					if all then
						act.end_view(false)
					end
				end)
			elseif chosen == "discard" then
				act.end_view(true)
			end
		end)
	end)
end

-- Hands the pane to a shell in the project; the editor comes back when it ends.
function act.shell()
	if not (S.boot and S.boot.handoff) then
		kit.toast("There is no terminal to hand over here.", "warn")
		return
	end
	docs.flush_all(function()
		local function hand()
			act.keep_ui(function()
				kit.call("handoff", { kind = "shell" }, function(answer, err)
					if err then
						kit.toast(err.message, "bad")
					elseif answer.state == "scheduled" then
						S.handing_off = "shell"
						act.set_overlay(nil)
					elseif answer.state == "busy" then
						kit.toast("The pane is already being handed over.", "warn")
					else
						kit.toast("This terminal cannot give the pane to a shell yet.", "warn")
					end
					return nil
				end)
			end)
		end
		if S.settings.autoSave then
			act.save_all(function()
				hand()
			end)
		else
			hand()
		end
	end)
end

return actions
