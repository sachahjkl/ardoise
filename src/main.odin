// ardoise: a terminal that keeps your shells alive. src/md/README.md says how it is built.
package ardoise

import "core:fmt"
import "core:os"
import "core:strings"
import "gt:cli"
import host "gt:host"
import instance "gt:instance"
import "gt:platform"
import prefs_page "gt:prefs_page"
import "gt:process"
import setup "gt:setup"

APP_VERSION :: "0.2.0"
APP_NAME    :: "ardoise"
APP_TITLE   :: "Ardoise"
APP_FOLDER  :: "FromentSoftware" + platform.USER_DIR_SEPARATOR + APP_TITLE
// libghostty-vt's commit, the one tools/ardoisetool/build.odin pins: a server of another one sends VT text, not snapshots
VT_COMMIT   :: "0fa3d577a5614150ff8e2c152de5fb9d5c6d2dec"

main :: proc() {
	trace_mark(.Process)
	cli.exit(run(os.args[1:]))
}

USAGE :: `ardoise: a terminal that keeps your shells alive

  ardoise                       a window on your sessions (a running ardoise opens a new tab in its window)
  ardoise ls                    the sessions, their tabs and panes
  ardoise new [name] [--dir d]  a session
  ardoise run [--wait] [--capture] [--session id] -- command...
                                a command in a new tab; --wait gives its exit code (and its output with --capture)
  ardoise capture <pane> [--vt|--html]   a pane's screen and scrollback
  ardoise send <pane> <text>    text typed into a pane
  ardoise kill <session>        a session's panes hung up
  ardoise attach [ssh://user@host]   a window on another computer's sessions
  ardoise api list | describe <method> | call <method> [json]   the server's API
  --host ssh://user@host        (with the verbs above) another computer's server, over ssh
  ardoise events                the server's events, one JSON line each
  ardoise server [--stdio]      the server (--stdio: this machine's server on the standard input and output, for ssh)
  ardoise --setup | --install | --uninstall | --status   the install
  ardoise version
  --pref name=value             a preference for this run only
  --trace-start                 the start's steps and their times, on the standard error
`

run :: proc(given: []string) -> cli.Exit {
	cmd, given_args := setup.command_of(given)
	args := given_args[:]
	if setup.command_alone(cmd) { return setup.command_run(cmd, setup_options(), process.console_write) }
	setup_asked := cmd == .Setup
	if len(args) > 0 {
		switch args[0] {
		case "server":
			return server_main(args[1:])
		case "ls", "new", "run", "capture", "send", "kill", "api", "events":
			return cli_main(args)
		case "version", "--version":
			fmt.println(APP_NAME, APP_VERSION)
			return .Done
		case "help", "-h", "--help":
			fmt.print(USAGE)
			return .Done
		}
	}
	remote := ""
	prefs := make([dynamic]string, context.temp_allocator)
	for i := 0; i < len(args); i += 1 {
		a := args[i]
		switch {
		case a == "--trace-start":
			trace_on = true
		case a == "attach" && i + 1 < len(args):
			i += 1
			remote = args[i]
		case a == "--pref" && i + 1 < len(args):
			i += 1
			append(&prefs, "--pref", args[i])
		case strings.has_prefix(a, "--pref="):
			append(&prefs, a)
		case:
			fmt.eprint(USAGE)
			return .Usage
		}
	}

	// The server first: its connection (and its start, when none runs) goes on a thread of its own while the window
	// opens. The window then finds its panes' screens filling (src/md/features/budgets.md, "Start").
	conn := conn_start(remote)

	// One window per person: a second start asks the first for a new tab, and ends. A window on another computer is
	// a process of its own (its own connection, over ssh), beside the first.
	outcome: instance.Outcome = .First
	owner: instance.Owner
	if remote == "" {
		message := app_message_make(platform.activation_token_from_env(context.temp_allocator), remote, setup_asked)
		outcome, owner = instance.acquire({name = app_instance_name()}, transmute([]u8)message)
		if outcome == .Forwarded { conn_stop(conn); return .Done }
	} else {
		outcome = .Other_Instance
	}

	p := host.program_start({name = APP_NAME, folder = APP_FOLDER, version = APP_VERSION})
	context.logger = p.logger
	defer host.program_end(&p)

	app := app_open({conn = conn, pref_args = prefs[:], last_crash = p.last_crash})
	if app == nil {
		if outcome == .First { instance.owner_stop(&owner) }
		conn_stop(conn)
		fmt.eprintln("ardoise: no window could be opened")
		return .Failed
	}
	trace_mark(.Window)
	server: ^instance.Server
	if outcome == .First { server = instance.serve_start(owner, app_message, app) }
	platform.show_window(app.main.win)
	prefs_page.install_offer(&app.install, &app.main.state, offer = SETUP_AT_START && !setup_asked)
	if setup_asked { prefs_page.install_open(&app.install) }
	for !app.quit && !platform.is_closed(app.main.win) {
		host.hosts_wait({&app.main})
		app_step(app)
	}
	instance.serve_stop(server)
	app_close(app)
	return .Done
}
