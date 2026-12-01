package ardoise

// Every act of the program, named once: its label, group, keys and icon (gui_toolkit's commands). The same table gives
// the keys, the tools' tips, the command palette (Ctrl+Shift+P) and the sheet of the keys (F1). Its keys are the
// window's: a pane never gets them (input.odin leaves them to the interface). Ctrl+K is the sessions' switcher: the
// palette opened on its sessions (palette_sources.odin).

import "core:slice"
import i18n "gt:i18n"
import lucide "gt:lucide"
import "gt:platform"
import prefs_page "gt:prefs_page"
import "gt:ui"

Action :: enum u8 {
	Sessions,
	New_Session,
	Sidebar,
	Add_Host,
	New_Tab,
	Close_Pane,
	Close_Tab,
	Split_Right,
	Split_Down,
	Next_Tab,
	Previous_Tab,
	Focus_Left,
	Focus_Right,
	Focus_Up,
	Focus_Down,
	Previous_Prompt,
	Next_Prompt,
	Copy,
	Paste,
	Select_All,
	Clear,
	Rename_Tab,
	Rename_Session,
	Kill_Session,
	Settings,
	Shortcuts,
	Commands,
	New_Window,
	Minimize,
	Maximize,
	Full_Screen,
	Check_Updates,
	Update_Install,
	Update_Restart,
	About,
	Website,
	Report,
	Changelog,
	Settings_Folder,
	Version_Copy,
	Theme_Next,
	Theme_Previous,
	Density,
	Animations,
	Text_Bigger,
	Text_Smaller,
	Text_Reset,
	Restart,
	Quit,
}

@(private = "file")
Action_Def :: struct { action: Action, cmd: ui.Command }

// Split into two tables and filled at init: one non-constant [Action]ui.Command exceeds Odin's 4 KiB codegen warning
// threshold (i18n.later is a procedure call), while keeping the key and tag slices in static storage.
@(private = "file")
TERMINAL_ACTIONS := [?]Action_Def{
	{.Sessions,        {id = "sessions", label = i18n.later("Switch session…"), group = i18n.later("Sessions"), keys = {{.K, {.Ctrl, .Shift}}}, icon = lucide.LAYERS_2, tags = {"session", "project", "switch", "go to"}, scope = .Window}},
	{.New_Session,     {id = "new_session", label = i18n.later("New session"), group = i18n.later("Sessions"), keys = {{.N, {.Ctrl, .Shift}}}, icon = lucide.FOLDER_PLUS, tags = {"session", "project", "workspace"}, scope = .Window}},
	{.Rename_Session,  {id = "rename_session", label = i18n.later("Rename the session…"), group = i18n.later("Sessions"), icon = lucide.PENCIL, tags = {"name", "title"}, scope = .Window}},
	{.Sidebar,         {id = "sidebar", label = i18n.later("Computers and sessions"), group = i18n.later("Sessions"), keys = {{.B, {.Ctrl, .Shift}}}, icon = lucide.PANEL_LEFT, tags = {"sidebar", "hosts", "computers", "remote", "servers"}, scope = .Window, toggle = true}},
	{.Add_Host,        {id = "add_host", label = i18n.later("Add a computer…"), group = i18n.later("Sessions"), icon = lucide.SERVER, tags = {"host", "remote", "server", "rex", "tailscale", "ssh"}, scope = .Window}},
	{.Kill_Session,    {id = "kill_session", label = i18n.later("End the session"), group = i18n.later("Sessions"), icon = lucide.TRASH_2, tags = {"kill", "close", "stop", "quit"}, scope = .Window}},
	{.New_Tab,         {id = "new_tab", label = i18n.later("New tab"), group = i18n.later("Tabs"), keys = {{.T, {.Ctrl, .Shift}}}, icon = lucide.PLUS, tags = {"tab", "shell", "open"}, scope = .Window}},
	{.Close_Pane,      {id = "close_pane", label = i18n.later("Close the pane"), group = i18n.later("Panes"), keys = {{.W, {.Ctrl, .Shift}}}, icon = lucide.X, tags = {"close", "exit", "kill"}, scope = .Window}},
	{.Close_Tab,       {id = "close_tab", label = i18n.later("Close the tab"), group = i18n.later("Tabs"), icon = lucide.X, tags = {"close", "exit"}, scope = .Window}},
	{.Split_Right,     {id = "split_right", label = i18n.later("Split right"), group = i18n.later("Panes"), keys = {{.D, {.Ctrl, .Shift}}}, icon = lucide.COLUMNS_2, tags = {"split", "vertical", "side by side", "pane"}, scope = .Window}},
	{.Split_Down,      {id = "split_down", label = i18n.later("Split down"), group = i18n.later("Panes"), keys = {{.E, {.Ctrl, .Shift}}}, icon = lucide.ROWS_2, tags = {"split", "horizontal", "below", "pane"}, scope = .Window}},
	{.Next_Tab,        {id = "next_tab", label = i18n.later("Next tab"), group = i18n.later("Tabs"), keys = {{.Tab, {.Ctrl}}, {.Page_Down, {.Ctrl}}}, icon = lucide.CHEVRON_RIGHT, tags = {"tab", "switch"}, scope = .Window}},
	{.Previous_Tab,    {id = "previous_tab", label = i18n.later("Previous tab"), group = i18n.later("Tabs"), keys = {{.Tab, {.Ctrl, .Shift}}, {.Page_Up, {.Ctrl}}}, icon = lucide.CHEVRON_LEFT, tags = {"tab", "switch"}, scope = .Window}},
	{.Focus_Left,      {id = "focus_left", label = i18n.later("Pane on the left"), group = i18n.later("Panes"), keys = {{.Left, {.Ctrl, .Alt}}}, icon = lucide.ARROW_LEFT, tags = {"pane", "move", "focus"}, scope = .Window}},
	{.Focus_Right,     {id = "focus_right", label = i18n.later("Pane on the right"), group = i18n.later("Panes"), keys = {{.Right, {.Ctrl, .Alt}}}, icon = lucide.ARROW_RIGHT, tags = {"pane", "move", "focus"}, scope = .Window}},
	{.Focus_Up,        {id = "focus_up", label = i18n.later("Pane above"), group = i18n.later("Panes"), keys = {{.Up, {.Ctrl, .Alt}}}, icon = lucide.ARROW_UP, tags = {"pane", "move", "focus"}, scope = .Window}},
	{.Focus_Down,      {id = "focus_down", label = i18n.later("Pane below"), group = i18n.later("Panes"), keys = {{.Down, {.Ctrl, .Alt}}}, icon = lucide.ARROW_DOWN, tags = {"pane", "move", "focus"}, scope = .Window}},
	{.Previous_Prompt, {id = "previous_prompt", label = i18n.later("Previous command"), group = i18n.later("Panes"), keys = {{.Up, {.Ctrl, .Shift}}}, icon = lucide.CHEVRONS_UP, tags = {"prompt", "osc 133", "jump", "scroll"}, scope = .Window}},
	{.Next_Prompt,     {id = "next_prompt", label = i18n.later("Next command"), group = i18n.later("Panes"), keys = {{.Down, {.Ctrl, .Shift}}}, icon = lucide.CHEVRONS_DOWN, tags = {"prompt", "osc 133", "jump", "scroll"}, scope = .Window}},
	{.Copy,            {id = "copy", label = i18n.later("Copy"), group = i18n.later("Edit"), keys = {{.C, {.Ctrl, .Shift}}}, icon = lucide.COPY, tags = {"clipboard", "selection"}, scope = .Window}},
	{.Paste,           {id = "paste", label = i18n.later("Paste"), group = i18n.later("Edit"), keys = {{.V, {.Ctrl, .Shift}}}, icon = lucide.CLIPBOARD_PASTE, tags = {"clipboard"}, scope = .Window}},
	{.Select_All,      {id = "select_all", label = i18n.later("Select all"), group = i18n.later("Edit"), keys = {{.A, {.Ctrl, .Shift}}}, icon = lucide.SCAN_TEXT, tags = {"selection", "everything"}, scope = .Window}},
	{.Clear,           {id = "clear", label = i18n.later("Clear the history"), group = i18n.later("Edit"), icon = lucide.ERASER, tags = {"clear", "reset", "scrollback"}, scope = .Window}},
	{.Rename_Tab,      {id = "rename_tab", label = i18n.later("Rename the tab…"), group = i18n.later("Tabs"), icon = lucide.PENCIL, tags = {"name", "title"}, scope = .Window}},
	{.Settings,        {id = "settings", label = i18n.later("Settings"), group = i18n.later("Ardoise"), keys = {{.Comma, {.Ctrl}}}, icon = lucide.SETTINGS, tags = {"preferences", "options", "configuration"}, scope = .Window, toggle = true}},
	{.Shortcuts,       {id = "shortcuts", label = i18n.later("Keyboard shortcuts"), group = i18n.later("Ardoise"), keys = {{.F1, {}}}, icon = lucide.KEYBOARD, tags = {"keys", "help", "cheat sheet"}, scope = .Window}},
	{.Commands,        {id = "commands", label = i18n.later("Command palette…"), group = i18n.later("Ardoise"), keys = {{.K, {.Ctrl}}, {.P, {.Ctrl, .Shift}}}, icon = lucide.COMMAND, tags = {"palette", "actions", "search", "sessions", "settings"}, scope = .Window}},
}

@(private = "file")
PROGRAM_ACTIONS := [?]Action_Def{
	{.New_Window,      {id = "new_window", label = i18n.later("New window"), group = i18n.later("Window"), icon = lucide.APP_WINDOW, tags = {"window", "open"}, scope = .Window}},
	{.Minimize,        {id = "minimize", label = i18n.later("Minimize"), group = i18n.later("Window"), icon = lucide.MINUS, tags = {"hide", "taskbar"}, scope = .Window}},
	{.Maximize,        {id = "maximize", label = i18n.later("Maximize"), group = i18n.later("Window"), icon = lucide.MAXIMIZE, tags = {"window", "restore"}, scope = .Window}},
	{.Full_Screen,     {id = "full_screen", label = i18n.later("Full screen"), group = i18n.later("Window"), keys = {{.F11, {}}}, icon = lucide.MAXIMIZE_2, tags = {"fullscreen", "kiosk"}, scope = .Window, toggle = true}},
	{.Check_Updates,   {id = "check_updates", label = i18n.later("Check for updates"), group = i18n.later("Ardoise"), icon = lucide.REFRESH_CW, tags = {"update", "version", "new"}, scope = .Window}},
	{.Update_Install,  {id = "update_install", label = i18n.later("Install the update"), group = i18n.later("Ardoise"), icon = lucide.DOWNLOAD, tags = {"update"}, scope = .Window}},
	{.Update_Restart,  {id = "update_restart", label = i18n.later("Restart to update"), group = i18n.later("Ardoise"), icon = lucide.ROTATE_CW, tags = {"update", "restart"}, scope = .Window}},
	{.About,           {id = "about", label = i18n.later("About Ardoise"), group = i18n.later("Ardoise"), icon = lucide.INFO, tags = {"version", "credits"}, scope = .Window}},
	{.Website,         {id = "website", label = i18n.later("Ardoise's website"), group = i18n.later("Ardoise"), icon = lucide.GLOBE, tags = {"site", "home page", "web"}, scope = .Window}},
	{.Report,          {id = "report", label = i18n.later("Report a problem"), group = i18n.later("Ardoise"), icon = lucide.BUG, tags = {"bug", "issue", "feedback"}, scope = .Window}},
	{.Changelog,       {id = "changelog", label = i18n.later("What's new"), group = i18n.later("Ardoise"), icon = lucide.SCROLL_TEXT, tags = {"changes", "release notes", "news"}, scope = .Window}},
	{.Settings_Folder, {id = "settings_folder", label = i18n.later("Open the settings folder"), group = i18n.later("Ardoise"), icon = lucide.FOLDER_COG_2, tags = {"config", "preferences", "files"}, scope = .Window}},
	{.Version_Copy,    {id = "version_copy", label = i18n.later("Copy the version"), group = i18n.later("Ardoise"), icon = lucide.CLIPBOARD_COPY, tags = {"version", "about"}, scope = .Window}},
	{.Theme_Next,      {id = "theme_next", label = i18n.later("Next theme"), group = i18n.later("Appearance"), icon = lucide.PALETTE, tags = {"colours", "look"}, scope = .Window}},
	{.Theme_Previous,  {id = "theme_previous", label = i18n.later("Previous theme"), group = i18n.later("Appearance"), icon = lucide.PALETTE, tags = {"colours", "look"}, scope = .Window}},
	{.Density,         {id = "density", label = i18n.later("Compact rows"), group = i18n.later("Appearance"), icon = lucide.ROWS_4, tags = {"density", "compact", "comfortable"}, scope = .Window, toggle = true}},
	{.Animations,      {id = "animations", label = i18n.later("Animations"), group = i18n.later("Appearance"), icon = lucide.SPARKLES, tags = {"motion", "reduce"}, scope = .Window, toggle = true}},
	{.Text_Bigger,     {id = "text_bigger", label = i18n.later("Bigger interface text"), group = i18n.later("Appearance"), icon = lucide.A_LARGE_SMALL, tags = {"font", "size"}, scope = .Window}},
	{.Text_Smaller,    {id = "text_smaller", label = i18n.later("Smaller interface text"), group = i18n.later("Appearance"), icon = lucide.A_LARGE_SMALL, tags = {"font", "size"}, scope = .Window}},
	{.Text_Reset,      {id = "text_reset", label = i18n.later("Interface text at its size"), group = i18n.later("Appearance"), icon = lucide.A_LARGE_SMALL, tags = {"font", "size", "default"}, scope = .Window}},
	{.Restart,         {id = "restart", label = i18n.later("Restart Ardoise"), group = i18n.later("Ardoise"), icon = lucide.ROTATE_CW, tags = {"reload", "relaunch"}, scope = .Window}},
	{.Quit,            {id = "quit", label = i18n.later("Quit (the sessions go on)"), group = i18n.later("Ardoise"), keys = {{.Q, {.Ctrl, .Shift}}}, icon = lucide.LOG_OUT, tags = {"exit", "close"}, scope = .Window}},
}

ACTIONS: [Action]ui.Command

@(init)
actions_init :: proc "contextless" () {
	for e in TERMINAL_ACTIONS { ACTIONS[e.action] = e.cmd }
	for e in PROGRAM_ACTIONS { ACTIONS[e.action] = e.cmd }
}

actions_known :: proc() -> []ui.Command { return slice.enumerated_array(&ACTIONS) }

// Whether a key event is one of the window's (its default keys): such a key never goes to a pane.
action_key :: proc(key: platform.Key, mods: platform.Modifiers) -> bool {
	for a in Action { for k in ACTIONS[a].keys { if k.key == key && k.mods == mods { return true } } }
	return false
}

action_enabled :: proc(app: ^App, a: Action) -> bool {
	#partial switch a {
	case .Update_Install:  return update_available(app)
	case .Update_Restart:  return update_installed(app)
	case .Check_Updates:   return has_updater(app)
	case .Copy, .Paste, .Select_All, .Clear, .Close_Pane, .Split_Right, .Split_Down, .Previous_Prompt, .Next_Prompt:
		return focused_pane(app) != nil
	case .New_Tab, .Close_Tab, .Next_Tab, .Previous_Tab, .Rename_Tab, .Rename_Session, .Kill_Session:
		return shown_session(app) != nil
	}
	return true
}

action_on :: proc(app: ^App, a: Action) -> bool {
	#partial switch a {
	case .Settings:    return app.settings_open
	case .Sidebar:     return app.settings.sidebar
	case .Full_Screen: return platform.is_fullscreen(app.main.win)
	}
	return false
}

action_run :: proc(app: ^App, a: Action) {
	if !action_enabled(app, a) { return }
	switch a {
	case .Sessions:        palette_open_on(app, .Go_To)
	case .New_Session:     session_new(app, "")
	case .Sidebar:         pref_set_string(app, SIDEBAR_PREF, app.settings.sidebar ? "false" : "true")
	case .Add_Host:        host_add_ask(app)
	case .Rename_Session:  rename_ask(app, .Session)
	case .Kill_Session:    session_kill(app)
	case .New_Tab:         tab_new(app)
	case .Close_Pane:      pane_close(app)
	case .Close_Tab:       tab_close(app)
	case .Split_Right:     pane_split(app, "right")
	case .Split_Down:      pane_split(app, "down")
	case .Next_Tab:        tab_step(app, 1)
	case .Previous_Tab:    tab_step(app, -1)
	case .Focus_Left:      focus_move(app, {-1, 0})
	case .Focus_Right:     focus_move(app, {1, 0})
	case .Focus_Up:        focus_move(app, {0, -1})
	case .Focus_Down:      focus_move(app, {0, 1})
	case .Previous_Prompt: prompt_jump(app, -1)
	case .Next_Prompt:     prompt_jump(app, 1)
	case .Copy:            copy_selection(app)
	case .Paste:           paste_ask(app)
	case .Select_All:      if pv := focused_pane(app); pv != nil { select_all_of(pv) }
	case .Clear:           pane_clear(app)
	case .Rename_Tab:      rename_ask(app, .Tab)
	case .Settings:        settings_toggle(app)
	case .Shortcuts:       ui.shortcuts_sheet_open(&app.sheet, actions_known(), APP_TITLE)
	case .Commands:        ui.palette_open(&app.palette, "")
	case .New_Window:      act_new_window(app)
	case .Minimize:        act_minimize(app)
	case .Maximize:        act_maximize(app)
	case .Full_Screen:     act_full_screen(app)
	case .Check_Updates:   act_update_check(app)
	case .Update_Install:  act_update_install(app)
	case .Update_Restart:  app_restart(app)
	case .About:           act_about(app)
	case .Website:         act_website(app)
	case .Report:          act_report(app)
	case .Changelog:       act_changelog(app)
	case .Settings_Folder: act_settings_folder(app)
	case .Version_Copy:    act_version_copy(app)
	case .Theme_Next:      act_theme_next(app)
	case .Theme_Previous:  act_theme_previous(app)
	case .Density:         act_density(app)
	case .Animations:      act_animations(app)
	case .Text_Bigger:     act_text_bigger(app)
	case .Text_Smaller:    act_text_smaller(app)
	case .Text_Reset:      act_text_reset(app)
	case .Restart:         app_restart(app)
	case .Quit:            app.quit = true
	}
}

// The window's keys, read in every page before anything else; the palette's first.
window_keys :: proc(app: ^App) {
	if ui.key_press(.K, {.Ctrl}) && !ui.palette_is_open(&app.palette) { action_run(app, .Commands); return }
	if palette_keys(app) { return }
	for a in Action {
		if ui.command_pressed(ACTIONS[a], !action_enabled(app, a)) { action_run(app, a); return }
	}
}

// The palette is the toolkit's: its commands source lists the actions, prefs_page's settings source the settings (`:`),
// ardoise's the sessions (`@`).
Palette_State :: struct {
	disabled: [Action]bool,
	version:  u64,
	made_for: u64,
	made:     bool,
	settings: prefs_page.Palette_Settings,
	sources:  Palette_Sources,
}

palette_init :: proc(app: ^App) {
	if !app.headless { ui.palette_memory_open(&app.palette, &app.main.state, palette_choices_path()) }
	open :: proc(user: rawptr) { (^App)(user).settings_open = true }
	options :: proc(user: rawptr) -> prefs_page.Page_Options { return settings_options((^App)(user)) }
	prefs_page.palette_settings_add(&app.palette, &app.palette_state.settings, &app.prefs, &app.settings_page, options, open, app)
	palette_sources_add(app)
}

@(private = "file")
palette_give :: proc(app: ^App) {
	ps := &app.palette_state
	key := app.model_serial ~ u64(app.focus) << 32 ~ u64(app.settings_open) << 63
	if has_updater(app) { key ~= 0x55 }
	if !ps.made || key != ps.made_for {
		for a in Action { ps.disabled[a] = !action_enabled(app, a) }
		ps.made_for, ps.made = key, true
		ps.version += 1
	}
	ui.palette_commands(&app.palette, slice.enumerated_array(&ACTIONS), slice.enumerated_array(&ps.disabled), {version = ps.version})
}

palette_keys :: proc(app: ^App) -> bool {
	if !ui.palette_keys(&app.palette) { return false }
	palette_give(app)
	return true
}

// The palette's choice and what can act, kept while it is open: at each build.
actions_build :: proc(app: ^App) {
	if c, ok := ui.palette_chosen(&app.palette); ok {
		if i, is := ui.palette_chosen_command(&app.palette, c); is && i >= 0 && i < len(Action) { action_run(app, Action(i)) }
	}
	if ui.palette_is_open(&app.palette) { palette_give(app) }
}
