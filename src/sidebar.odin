package ardoise

// The tower: every host, its state and its sessions, beside the panes (src/md/features/hosts.md). A session's row opens
// it; a host's row makes a session there, and its menu removes it. Built from what the interface holds: each host's
// model and its connection's state, read atomically.

import "core:fmt"
import "core:sync"
import i18n "gt:i18n"
import lucide "gt:lucide"
import "gt:ui"

SIDEBAR_EM :: 15
HOST_MENU  :: "###host_menu"

sidebar_build :: proc(app: ^App, em: f32) {
	// (a margin all around: no row touches the window's edge or the rule)
	ui.next({width = ui.px(em * SIDEBAR_EM), height = ui.fill(), axis = .X})
	side := ui.build_box({.Clip}, "###sidebar")
	if ui.parent(side) {
		ui.space(ui.SPACE_2)
		ui.next({width = ui.fill(), height = ui.fill(), axis = .Y})
		if ui.column() {
			ui.space(ui.SPACE_2)
			for h in hosts_shown(app.hosts) {
				host_row(app, h)
				if h.model == nil { continue }
				for &s in h.model.sessions { session_row(app, h, &s, em) }
			}
			ui.next({width = ui.fill(), height = ui.fill()})
			ui.build_box({}, "###sidebar_room")
			c := ACTIONS[.Add_Host]
			sig := ui.button("###add_host", text = i18n.tr(c.label), icon = c.icon, o = {face = .Ghost, quiet = true, left = true, icon_font = ui.lucide_icons()})
			ui.act_command(sig.box, c.id)
			if sig.clicked { action_run(app, .Add_Host) }
			ui.space(ui.SPACE_2)
		}
		ui.space(ui.SPACE_2)
	}
	ui.next({width = ui.px(1), height = ui.fill(), bg = ui.theme_color("border")})
	ui.build_box({.Draw_Background}, "###sidebar_rule")
}

// A host: its state as its icon, its address and what went wrong in its tip. A click makes a session there.
@(private = "file")
host_row :: proc(app: ^App, h: ^Host) {
	state := h.conn != nil ? sync.atomic_load(&h.conn.state) : Conn_State.Lost
	icon := h == app.hosts.local ? lucide.LAPTOP : lucide.SERVER
	tip: string
	switch state {
	case .Ready:      tip = i18n.tr("Connected")
	case .Connecting: icon, tip = lucide.LOADER, i18n.tr("Connecting…")
	case .Lost:       icon, tip = lucide.SERVER_OFF, conn_why(h.conn, i18n.tr("Not reachable: trying again"))
	case .Refused:    icon, tip = lucide.SERVER_CRASH, conn_why(h.conn, i18n.tr("Refused"))
	}
	if len(h.endpoints) > 0 { tip = fmt.tprintf("%s · %s", h.endpoints[0], tip) }
	sig := ui.button(fmt.tprintf("###host_%p", h), text = h.label, icon = icon,
		o = {face = .Ghost, left = true, width = ui.fill(), tip = tip, icon_font = ui.lucide_icons(), lit = app.menu_host == h && ui.menu_is_open(HOST_MENU)})
	if sig.clicked && state == .Ready { host_new_session(app, h) }
	if sig.right_clicked {
		app.menu_host = h
		ui.menu_open(HOST_MENU, ui.mouse_pos())
	}
}

@(private = "file")
session_row :: proc(app: ^App, h: ^Host, s: ^Session_M, em: f32) {
	shown := app.host == h && app.session == s.id
	// (under its host, a step in)
	ui.next({width = ui.fill(), height = ui.px(ui.dense(em * TOOL_EM))})
	if ui.row(.Center) {
		ui.space(ui.SPACE_4)
		sig := ui.button(fmt.tprintf("###sess_%p_%d", h, s.id), text = s.name, icon = lucide.LAYERS_2,
			o = {face = .Row, left = true, width = ui.fill(), selected = shown, icon_font = ui.lucide_icons()})
		if sig.clicked { host_show(app, h, s.id) }
		// (its menu acts on the session shown: it is shown first)
		if sig.right_clicked {
			host_show(app, h, s.id)
			ui.menu_open(SESSION_MENU, ui.mouse_pos())
		}
	}
}

// The host's menu: a session there; removing it from the list (not this computer).
host_menu_build :: proc(app: ^App, em: f32) {
	if ui.menu(HOST_MENU, em * MENU_WIDTH_EM) {
		h := app.menu_host
		ready := h != nil && h.conn != nil && sync.atomic_load(&h.conn.state) == .Ready
		if ui.menu_item(i18n.tr("New session here"), "", disabled = !ready, icon = lucide.FOLDER_PLUS).clicked { host_new_session(app, h) }
		if h != nil && h != app.hosts.local {
			ui.menu_separator()
			if ui.menu_item(i18n.tr("Remove this computer…"), "", icon = lucide.TRASH_2).clicked { host_remove_ask(app, h) }
		}
	}
}
