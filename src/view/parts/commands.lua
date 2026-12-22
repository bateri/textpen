-- Every command, with its keys: the palette lists them, the help shows them, the host lists them
-- with its own, and their keys run them. A key the terminal keeps for itself (bateri's ⌘T, ⌘W, ⌘P,
-- ⌘D, ⌘[ ⌘], ⌘1–9) never reaches the page, so no command depends on one: each is in the palette
-- too, and the editor's own that the terminal takes have another key here (⌃G for the next
-- occurrence, ⌃⇧↑ ⌃⇧↓ for a caret above or below).
--
-- The keys are written with `mod`, the main modifier of the keyboard (⌘ on a Mac, Ctrl elsewhere, a
-- terminal that draws the page itself too); the few that differ by keyboard are in `lib/chords.lua`.
--
-- A command whose keys are the editor's own (`shown`, not `keys`) is listed with them and runs
-- the same command on the editor; its keys stay the editor's. `keys` is the words of one set of
-- keys or a list of them, each doing the command, the first the one shown. `when` says whether the
-- command can be done now; `here`, whether this run of textpen has it at all: one it has not is listed
-- nowhere.

local kit = require("../lib/kit")
local text = require("../lib/text")
local docs = require("./docs")
local pdf = require("./pdf")
local pictures = require("./pictures")
local textsize = require("./textsize")
local changes = require("./changes")
local compare = require("./compare")
local editor_menu = require("./editor_menu")
local uploads = require("./uploads")
local chords = require("../lib/chords")

local b, S, act = kit.b, kit.S, kit.act

local commands = {}

local function has_file()
	return docs.active() ~= nil
end

local function tab_count()
	return #S.tabs
end

-- An editor command on the file shown, the keyboard back in it.
local function on_editor(request)
	return function()
		local doc = docs.active()
		if not doc then
			return
		end
		act.focus_editor()
		b.tell_editor(doc.id, request)
	end
end

local list = {}

local function add(command)
	list[#list + 1] = command
end

-- --- Going places -------------------------------------------------------------------------------------

add({ id = "files", title = "Go to File", category = "Go", keys = "mod+k", run = function() act.open_palette("files") end })
add({ id = "commands", title = "Show All Commands", category = "Go", keys = "f1", run = function() act.open_palette("commands") end })
add({ id = "switch", title = "Switch to Open File", category = "Go", keys = "mod+e", when = function() return tab_count() > 0 end,
	run = function() act.open_palette("tabs") end })
add({ id = "line", title = "Go to Line", category = "Go", keys = "mod+l", when = has_file, run = function() act.open_palette("line") end })
add({ id = "language", title = "Change Language", category = "View", when = has_file, run = function() act.open_palette("language") end })

-- --- Changes against git ---------------------------------------------------------------------------------

local function has_changes()
	if compare.active() then
		local tab = docs.tab_of(S.active)
		return tab ~= nil and tab.compare ~= nil and #tab.compare.groups > 0
	end
	local doc = docs.active()
	return doc ~= nil and doc.hunks ~= nil and #doc.hunks > 0
end

-- The change before and after: in the comparison with the last commit those of it, else those of the
-- index (which open the peek).
local function go(step)
	if compare.active() then
		compare.go(step)
	else
		changes.go(step)
	end
end

add({ id = "compare", title = "Compare with Last Commit", category = "View", keys = chords.compare,
	when = function() return compare.active() or docs.active() ~= nil end,
	run = function() compare.toggle(S.active) end })
-- The folds of the comparison with the last commit are the page's: it folds the unchanged stretches of
-- both sides together, and the editor's own keys would fold one side alone.
local function comparing_in_editor()
	return compare.active() and S.overlay == nil and S.focus == "editor"
end
add({ id = "compare-collapse", title = "Collapse Unchanged Lines", category = "View", keys = chords.fold,
	when = comparing_in_editor, hidden = true, run = function() compare.collapse(S.active, true) end })
add({ id = "compare-expand", title = "Show All Lines", category = "View", keys = chords.unfold,
	when = comparing_in_editor, hidden = true, run = function() compare.expand(S.active) end })
add({ id = "next-change", title = "Go to Next Change", category = "Go", keys = "alt+f5", when = has_changes,
	run = function() go(1) end })
add({ id = "previous-change", title = "Go to Previous Change", category = "Go", keys = "alt+shift+f5", when = has_changes,
	run = function() go(-1) end })
add({ id = "revert-change", title = "Revert Change", category = "Edit", keys = "ctrl+shift+backspace",
	when = function()
		if compare.active() then
			local tab = docs.tab_of(S.active)
			return tab.doc ~= nil and compare.change_at(tab, docs.where(tab.doc).line - 1) ~= nil
		end
		return changes.peeking() or changes.at_caret() ~= nil
	end,
	run = function()
		if compare.active() then
			local tab = docs.tab_of(S.active)
			local at = tab.doc and compare.change_at(tab, docs.where(tab.doc).line - 1)
			if at then
				compare.revert(tab, at)
			end
			return
		end
		local doc, index = changes.at_caret()
		if S.peek then
			doc = docs.tab_of(S.peek.path) and docs.tab_of(S.peek.path).doc
			index = S.peek.index
		end
		if doc and index then
			changes.revert(doc, index)
		end
	end })
-- Esc closes the peek of a change, or, with none open and the keys in the editor, the comparison with
-- the last commit (one command: two with the same key would be one the host cannot tell apart). Several
-- carets go first: that Esc is the editor's.
local function esc_closes_comparison()
	local doc = docs.active()
	return compare.active() and S.overlay == nil and S.focus == "editor" and not S.find.open
		and (doc == nil or doc.one_range ~= false)
end
add({ id = "close-peek", title = "Close the Peek of a Change or the Comparison", category = "Go", keys = "escape",
	when = function()
		return changes.peeking() or esc_closes_comparison()
	end,
	hidden = true,
	run = function()
		if changes.peeking() then
			changes.close()
		else
			compare.exit(S.active)
		end
	end })

add({ id = "editor-menu", title = editor_menu.COMMAND.title, category = "Edit", keys = editor_menu.COMMAND.keys,
	when = has_file, run = function() editor_menu.at_caret() end })

-- --- Files ----------------------------------------------------------------------------------------------

add({ id = "save", title = "Save", category = "File", keys = "mod+s", when = has_file, run = function() act.save() end })
add({ id = "save-all", title = "Save All", category = "File", keys = "mod+alt+s",
	when = function()
		for _, tab in S.tabs do
			if tab.info and tab.info.dirty then
				return true
			end
		end
		return false
	end,
	run = function() act.save_all() end })
add({ id = "new-file", title = "New File", category = "File", keys = "mod+alt+n", run = function() act.create("file") end })
add({ id = "new-folder", title = "New Folder", category = "File", run = function() act.create("dir") end })
add({ id = "rename", title = "Rename", category = "File", keys = "f2",
	when = function() return (S.focus == "sidebar" and S.tree_selection or S.active) ~= nil end,
	run = function()
		local path = S.focus == "sidebar" and S.tree_selection or S.active
		if path then
			act.rename(path)
		end
	end })
add({ id = "delete", title = "Delete File", category = "File", when = function() return S.active ~= nil end,
	run = function() act.remove(S.active, false) end })
add({ id = "revert", title = "Revert File", category = "File",
	when = function()
		local tab = docs.tab_of(S.active)
		return tab ~= nil and tab.info ~= nil and tab.info.dirty == true
	end,
	run = function() act.revert(S.active) end })
add({ id = "draft-restore", title = "Restore Unsaved Changes from Last Time", category = "File",
	when = function()
		local tab = docs.tab_of(S.active)
		return tab ~= nil and tab.info ~= nil and tab.info.draft ~= nil
	end,
	run = function() act.draft(S.active, true) end })
add({ id = "draft-drop", title = "Discard Unsaved Changes from Last Time", category = "File",
	when = function()
		local tab = docs.tab_of(S.active)
		return tab ~= nil and tab.info ~= nil and tab.info.draft ~= nil
	end,
	run = function() act.draft(S.active, false) end })
add({ id = "conflict-reload", title = "Reload from Disk (Drop My Changes)", category = "File",
	when = function()
		local tab = docs.tab_of(S.active)
		return tab ~= nil and tab.info ~= nil and tab.info.conflict == true
	end,
	run = function() act.revert(S.active, false) end })
add({ id = "conflict-keep", title = "Keep My Changes over the Disk", category = "File",
	when = function()
		local tab = docs.tab_of(S.active)
		return tab ~= nil and tab.info ~= nil and tab.info.conflict == true
	end,
	run = function() act.keep_mine(S.active) end })
add({ id = "upload-files", title = "Upload Files", category = "File",
	when = function() return uploads.chosen_dir() ~= nil end,
	run = function()
		local dir = uploads.chosen_dir()
		if dir then
			uploads.choose(dir)
		end
	end })
add({ id = "download", title = "Download", category = "File",
	when = function() return uploads.chosen_file() ~= nil end,
	run = function()
		local path = uploads.chosen_file()
		if path then
			uploads.save_as(path)
		end
	end })
add({ id = "copy-path", title = "Copy Path", category = "File", when = function() return S.active ~= nil end,
	run = function() act.copy_path(S.active, false) end })
add({ id = "copy-absolute-path", title = "Copy Absolute Path", category = "File", when = function() return S.active ~= nil end,
	run = function() act.copy_path(S.active, true) end })
-- Over ssh the application would open on a screen the person is not at.
add({ id = "open-outside", title = "Open in Default App", category = "File", keys = "mod+shift+o",
	here = function() return S.boot ~= nil and not S.boot.remote end,
	when = function() return act.can_open_outside(S.active) end,
	run = function() act.open_outside(S.active) end })
add({ id = "reveal", title = "Reveal in Files", category = "File", when = function() return S.active ~= nil end,
	run = function()
		act.reveal(S.active)
		act.focus_sidebar("files")
	end })
add({ id = "eol", title = "Change Line Endings (LF / CRLF)", category = "File", when = has_file,
	run = function()
		local tab = docs.tab_of(S.active)
		if tab and tab.info then
			act.set_eol(tab.path, tab.info.eol == "lf" and "crlf" or "lf")
		end
	end })

-- --- Tabs -----------------------------------------------------------------------------------------------

add({ id = "close", title = "Close Tab", category = "Tabs", keys = "ctrl+w", when = function() return S.active ~= nil end,
	run = function() act.close_tab(S.active) end })
add({ id = "close-others", title = "Close Other Tabs", category = "Tabs", when = function() return tab_count() > 1 end,
	run = function() act.close_others(S.active) end })
add({ id = "close-all", title = "Close All Tabs", category = "Tabs", when = function() return tab_count() > 0 end,
	run = function() act.close_others(nil) end })
add({ id = "reopen", title = "Reopen Closed Tab", category = "Tabs", keys = "mod+shift+t", when = function() return act.can_reopen() end,
	run = function() act.reopen_closed() end })
add({ id = "next-tab", title = "Next Tab", category = "Tabs", keys = chords.next_tab, when = function() return tab_count() > 1 end,
	run = function() act.cycle_tab(1) end })
add({ id = "previous-tab", title = "Previous Tab", category = "Tabs", keys = chords.previous_tab, when = function() return tab_count() > 1 end,
	run = function() act.cycle_tab(-1) end })
add({ id = "move-tab-right", title = "Move Tab Right", category = "Tabs", keys = "ctrl+shift+page_down",
	when = function() return tab_count() > 1 end, run = function() act.move_tab(1) end })
add({ id = "move-tab-left", title = "Move Tab Left", category = "Tabs", keys = "ctrl+shift+page_up",
	when = function() return tab_count() > 1 end, run = function() act.move_tab(-1) end })
for index = 1, 9 do
	add({
		id = "tab-" .. index,
		title = "Go to Tab " .. index,
		category = "Tabs",
		keys = chords.tab(index),
		hidden = index > 1,
		when = function() return tab_count() >= index or (index == 9 and tab_count() > 0) end,
		run = function()
			-- The last tab is the ninth key, as in a browser.
			local tab = index == 9 and S.tabs[#S.tabs] or S.tabs[index]
			if tab then
				act.activate(tab.path)
			end
		end,
	})
end

-- --- View -------------------------------------------------------------------------------------------------

add({ id = "sidebar", title = "Toggle Sidebar", category = "View", keys = "mod+b", run = function() act.toggle_sidebar() end })
add({ id = "show-files", title = "Show Files", category = "View", keys = "mod+shift+e", run = function() act.focus_sidebar("files") end })
-- With the find bar open the key is what it is in any editor, the previous match.
add({ id = "show-changes", title = "Show Changes", category = "View", keys = "mod+shift+g",
	when = function() return not S.find.open end,
	run = function() act.focus_sidebar("changes") end })
add({ id = "changes-tree", title = "Toggle Changes as a Tree", category = "View",
	when = function() return S.git ~= nil end,
	run = function()
		act.focus_sidebar("changes")
		act.toggle_changes_tree()
	end })
add({ id = "focus", title = "Move Focus Between Sidebar and Editor", category = "View", keys = "f6", run = function() act.cycle_focus() end })
add({ id = "wrap", title = "Toggle Word Wrap", category = "View",
	run = function() act.change_settings({ wrap = not S.settings.wrap }) end })
add({ id = "whitespace", title = "Show Whitespace: None, Selection, Boundary, Trailing, All", category = "View",
	run = function()
		local order = { "none", "selection", "boundary", "trailing", "all" }
		local at = text.index_of(order, S.settings.whitespace) or 1
		local next_one = order[at % #order + 1]
		act.change_settings({ whitespace = next_one })
		kit.toast("Whitespace shown: " .. next_one, "info", 1.6)
	end })
add({ id = "indent-guides", title = "Toggle Indent Guides", category = "View",
	run = function() act.change_settings({ indentGuides = not S.settings.indentGuides }) end })
add({ id = "line-numbers", title = "Line Numbers: On, Relative, Off", category = "View",
	run = function()
		local order = { "on", "relative", "off" }
		local at = text.index_of(order, S.settings.lineNumbers) or 1
		local next_one = order[at % #order + 1]
		act.change_settings({ lineNumbers = next_one })
		kit.toast("Line numbers: " .. next_one, "info", 1.6)
	end })
add({ id = "preview", title = "Toggle Markdown Preview", category = "View", keys = "mod+shift+v",
	when = function() return S.active ~= nil and act.is_markdown(S.active) end,
	run = function() act.toggle_preview() end })
add({ id = "diff-decorations", title = "Toggle Changes in the Gutter", category = "View",
	run = function() act.change_settings({ diffDecorations = not S.settings.diffDecorations }) end })
add({ id = "hide-ignored", title = "Toggle Ignored Files in the Tree", category = "View",
	run = function() act.change_settings({ hideIgnored = not S.settings.hideIgnored }) end })
add({ id = "indentation", title = "Indentation", category = "View", run = function() act.open_palette("indent") end })
add({ id = "settings", title = "Settings", category = "textpen", keys = chords.settings, run = function() act.open_settings() end })
add({ id = "help", title = "Keyboard Shortcuts", category = "textpen", keys = chords.help, run = function() act.open_help() end })
add({ id = "shell", title = "Open a Shell Here", category = "textpen", keys = chords.shell,
	when = function() return S.boot ~= nil and S.boot.handoff == true end, run = function() act.shell() end })
add({ id = "quit", title = "Quit textpen", category = "textpen", keys = "ctrl+q", run = function() act.quit() end })

-- --- Search -------------------------------------------------------------------------------------------------

add({ id = "find", title = "Find", category = "Search", keys = "mod+f", run = function() act.find(false) end })
add({ id = "replace", title = "Replace", category = "Search", keys = "mod+alt+f", when = has_file, run = function() act.find(true) end })
add({ id = "search", title = "Search in Files", category = "Search", keys = "mod+shift+f", run = function() act.search_selection() end })
add({ id = "next-match", title = "Next Search Result", category = "Search", keys = "f4",
	when = function() return S.search.result ~= nil and S.search.result.matches > 0 end,
	run = function() act.open_match(1) end })
add({ id = "previous-match", title = "Previous Search Result", category = "Search", keys = "shift+f4",
	when = function() return S.search.result ~= nil and S.search.result.matches > 0 end,
	run = function() act.open_match(-1) end })

-- --- Editing: the editor's own keys ------------------------------------------------------------------------

add({ id = "undo", title = "Undo", category = "Edit", shown = "mod+z", when = has_file, run = on_editor({ command = "undo" }) })
add({ id = "redo", title = "Redo", category = "Edit", shown = chords.redo, when = has_file, run = on_editor({ command = "redo" }) })
add({ id = "comment", title = "Toggle Comment", category = "Edit", shown = chords.comment, when = has_file,
	run = on_editor({ command = "toggle_comment" }) })
add({ id = "block-comment", title = "Toggle Block Comment", category = "Edit", when = has_file,
	run = on_editor({ command = "toggle_block_comment" }) })
add({ id = "delete-line", title = "Delete Line", category = "Edit", keys = chords.delete_line, when = has_file,
	run = on_editor({ command = "delete_lines" }) })
add({ id = "select-line", title = "Select Line", category = "Selection", keys = chords.select_line, when = has_file,
	run = on_editor({ command = "select_line" }) })
add({ id = "duplicate-line-up", title = "Duplicate Line Up", category = "Edit", keys = "alt+shift+up", when = has_file,
	run = on_editor({ command = "duplicate_lines_up" }) })
add({ id = "join-lines", title = "Join Lines", category = "Edit", keys = chords.join_lines, when = has_file,
	run = on_editor({ command = "join_lines" }) })
add({ id = "insert-line", title = "Insert Line Below", category = "Edit", when = has_file,
	run = on_editor({ command = "insert_blank_line" }) })
add({ id = "split-line", title = "Split Line at the Caret", category = "Edit", when = has_file,
	run = on_editor({ command = "split_line" }) })
add({ id = "transpose", title = "Transpose Characters", category = "Edit", when = has_file,
	run = on_editor({ command = "transpose_chars" }) })
add({ id = "delete-to-start", title = "Delete to Start of Line", category = "Edit", when = has_file,
	run = on_editor({ command = "delete_to_line_start" }) })
add({ id = "delete-to-end", title = "Delete to End of Line", category = "Edit", when = has_file,
	run = on_editor({ command = "delete_to_line_end" }) })
add({ id = "move-line-up", title = "Move Line Up", category = "Edit", shown = "alt+up", when = has_file,
	run = on_editor({ command = "move_lines_up" }) })
add({ id = "move-line-down", title = "Move Line Down", category = "Edit", shown = "alt+down", when = has_file,
	run = on_editor({ command = "move_lines_down" }) })
add({ id = "duplicate-line", title = "Duplicate Line", category = "Edit", shown = "alt+shift+down", when = has_file,
	run = on_editor({ command = "duplicate_lines" }) })
add({ id = "indent", title = "Indent Line", category = "Edit", shown = "tab", when = has_file, run = on_editor({ command = "indent" }) })
add({ id = "outdent", title = "Outdent Line", category = "Edit", shown = "shift+tab", when = has_file, run = on_editor({ command = "outdent" }) })
add({ id = "fold", title = "Fold", category = "Edit", shown = chords.fold, when = has_file, run = on_editor({ command = "fold" }) })
add({ id = "unfold", title = "Unfold", category = "Edit", shown = chords.unfold, when = has_file, run = on_editor({ command = "unfold" }) })
add({ id = "fold-all", title = "Fold All", category = "Edit", keys = chords.fold_all, when = has_file,
	run = function()
		if compare.active() then
			compare.collapse(S.active, true)
		else
			on_editor({ command = "fold_all" })()
		end
	end })
add({ id = "unfold-all", title = "Unfold All", category = "Edit", keys = chords.unfold_all, when = has_file,
	run = function()
		if compare.active() then
			compare.collapse(S.active, false)
		else
			on_editor({ command = "unfold_all" })()
		end
	end })
add({ id = "select-all", title = "Select All", category = "Selection", shown = "mod+a", when = has_file,
	run = on_editor({ command = "select_all" }) })
add({ id = "select-next", title = "Add Next Occurrence", category = "Selection", keys = chords.select_next, when = has_file,
	run = on_editor({ command = "select_next" }) })
add({ id = "select-all-matches", title = "Select All Occurrences", category = "Selection", keys = "mod+shift+l", when = has_file,
	run = on_editor({ command = "select_occurrences" }) })
add({ id = "cursor-above", title = "Add Cursor Above", category = "Selection", keys = "ctrl+shift+up", when = has_file,
	run = on_editor({ command = "add_caret_above" }) })
add({ id = "cursor-below", title = "Add Cursor Below", category = "Selection", keys = "ctrl+shift+down", when = has_file,
	run = on_editor({ command = "add_caret_below" }) })

-- --- A PDF ------------------------------------------------------------------------------------------------------

local function in_pdf()
	return pdf.shown() ~= nil
end

local function finding_in_pdf()
	return S.find.open and S.find.pdf ~= nil and S.find.pdf == pdf.shown() and S.find.count > 0
end

add({ id = "pdf-zoom-in", title = "Zoom In", category = "PDF", keys = { "mod++", "mod+=" }, when = in_pdf,
	run = function() pdf.zoom(pdf.shown(), 1) end })
add({ id = "pdf-zoom-out", title = "Zoom Out", category = "PDF", keys = "mod+-", when = in_pdf,
	run = function() pdf.zoom(pdf.shown(), -1) end })
add({ id = "pdf-fit-width", title = "Fit Width", category = "PDF", keys = "mod+0", when = in_pdf,
	run = function() pdf.zoom(pdf.shown(), 0) end })
-- --- The size of the text --------------------------------------------------------------------------------------

-- Where a picture or a PDF is in front the keys zoom it; anywhere else they are the page's text size.
local function in_text()
	return not (pdf.shown() or pictures.shown())
end

add({ id = "text-bigger", title = "Bigger Text", category = "View", keys = { "mod++", "mod+=" }, when = in_text,
	run = function() textsize.step(1) end })
add({ id = "text-smaller", title = "Smaller Text", category = "View", keys = "mod+-", when = in_text,
	run = function() textsize.step(-1) end })
add({ id = "text-actual", title = "Actual Text Size", category = "View", keys = "mod+0", when = in_text,
	run = function() textsize.set(0) end })

-- --- A picture --------------------------------------------------------------------------------------------

local function in_picture()
	return pictures.shown() ~= nil
end

add({ id = "picture-zoom-in", title = "Zoom In", category = "Picture", keys = { "mod++", "mod+=" }, when = in_picture,
	run = function() pictures.zoom(pictures.shown(), 1) end })
add({ id = "picture-zoom-out", title = "Zoom Out", category = "Picture", keys = "mod+-", when = in_picture,
	run = function() pictures.zoom(pictures.shown(), -1) end })
add({ id = "picture-fit", title = "Fit", category = "Picture", keys = "mod+0", when = in_picture,
	run = function() pictures.zoom(pictures.shown(), 0) end })

add({ id = "pdf-go-to-page", title = "Go to Page", category = "Go", keys = chords.go_to_page, when = in_pdf,
	run = function() act.open_palette("page") end })
add({ id = "pdf-next-match", title = "Next Match in PDF", category = "Search", keys = chords.next_match, when = finding_in_pdf,
	run = function() act.pdf_step(1) end })
add({ id = "pdf-previous-match", title = "Previous Match in PDF", category = "Search", keys = chords.previous_match, when = finding_in_pdf,
	run = function() act.pdf_step(-1) end })
add({ id = "pdf-copy", title = "Copy", category = "Edit", keys = chords.copy, when = pdf.can_copy,
	run = function() pdf.copy(pdf.shown()) end })
add({ id = "pdf-select-all", title = "Select All", category = "Selection", keys = "mod+a", when = pdf.can_select,
	run = function() pdf.select_all(pdf.shown()) end })

local by_id = {}
for _, command in list do
	by_id[command.id] = command
end

function commands.get(id)
	return by_id[id]
end

local function here(command)
	return command.here == nil or command.here() == true
end

-- The commands this run of textpen has, whether they can be done now or not.
function commands.all()
	local out = {}
	for _, command in list do
		if here(command) then
			out[#out + 1] = command
		end
	end
	return out
end

-- Whether a command means anything now.
function commands.enabled(command)
	return here(command) and (command.when == nil or command.when() == true)
end

-- The commands that mean something now.
function commands.available()
	local out = {}
	for _, command in list do
		if commands.enabled(command) and not command.hidden then
			out[#out + 1] = command
		end
	end
	return out
end

-- Runs a command where it means something now; whether it did.
function commands.run(id)
	local command = by_id[id]
	if command and commands.enabled(command) then
		command.run()
		return true
	end
	return false
end

-- The keys of a command as a list of words.
local function keys_list(keys)
	if keys == nil then
		return {}
	elseif type(keys) == "table" then
		return keys
	end
	return { keys }
end

-- What a command shows and the keys it may claim do not change, so they are written once: the page
-- lists every command on each drawing.
local label_of = {}
local words_of = {}
local claims_of = {}
for _, command in list do
	label_of[command] = command.category .. ": " .. command.title
	local words = keys_list(command.keys)
	local claims = {}
	for index, one in words do
		claims[index] = string.lower(one)
	end
	words_of[command] = words
	claims_of[command] = claims
end

-- The page's outermost box with every command on it: the host lists them and runs them by their
-- keys, whatever has the keyboard. The host gives a key to the first command that has it, whether
-- that one can be done now or not, so a command that cannot be done leaves the keys that another
-- command that can has: ⌃G is the next occurrence in a file and the page to go to in a PDF (⌘D and
-- ⌘G off a Mac). Whether a command can be done is asked once a drawing.
function commands.on(root)
	local listed = commands.all()
	local enabled = {}
	local claimed = {}
	for index, command in listed do
		local can = commands.enabled(command)
		enabled[index] = can
		if can then
			for _, keys in claims_of[command] do
				claimed[keys] = true
			end
		end
	end
	for index, command in listed do
		local keys = command.keys
		local can = enabled[index]
		if not can and keys ~= nil then
			local kept = {}
			local claims = claims_of[command]
			for at, one in words_of[command] do
				if not claimed[claims[at]] then
					kept[#kept + 1] = one
				end
			end
			keys = #kept > 0 and kept or nil
		end
		root:command(command.id, label_of[command], keys, can)
	end
	return root
end

return commands
