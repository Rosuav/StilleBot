//Command advanced editor framework, and Script and Raw mode editors
import {choc, set_content, DOM, on} from "https://rosuav.github.io/choc/factory.js";
const {A, ABBR, B, BR, BUTTON, CANVAS, CODE, DIALOG, DIV, EM, FORM, H3, HEADER, INPUT, LABEL, LI, P, SECTION, SPAN, TD, TEXTAREA, TR, U, UL} = choc; //autoimport
import "https://cdnjs.cloudflare.com/ajax/libs/ace/1.44.0/ace.min.js"; //Editor for MustardScript
import "https://cdnjs.cloudflare.com/ajax/libs/ace/1.44.0/ext-language_tools.js"; //For syntax highlighting.
window.ace.config.set("basePath", "https://cdnjs.cloudflare.com/ajax/libs/ace/1.44.0/");
const tablist = ["Classic", "Graphical", "Mustard", "Raw"];
let defaulttab = "graphical"; //Can be overridden with prefs
document.body.appendChild(DIALOG({id: "advanced_view"}, SECTION([
	HEADER([
		H3("Edit trigger"),
		DIV(BUTTON({type: "button", className: "dialog_cancel"}, "x")),
		UL({id: "cmdviewtabset", className: "buttonbox"}, [...tablist.map(tab => LI(LABEL([
			INPUT({type: "radio", name: "editor", value: tab.toLowerCase(), accessKey: tab[0]}),
			SPAN([U(tab[0]), tab.slice(1)]),
		]))),
			LI(BUTTON({id: "makedefault"}, "Make default")),
		]),
	]),
	FORM({autocomplete: "off"}, [
		DIV({id: "command_details"}),
		DIV({id: "command_frame"}, [
			P({style: "margin: 0.5em 0 0 0"}, [ //Remove some margin to save space
				"Drag elements around and snap them into position to build a command. ",
				BR(), B("Double-click"),
				" an element to make changes to it.",
			]),
			DIV({id: "command_gui_position"}, [
				CANVAS({id: "command_gui", width: "800", height: "600"}),
				LABEL({id: "command_gui_keybinds"}, [
					ABBR({title: "Press ? to show keybinds"}, "?"), //Always visible
					INPUT({type: "checkbox"}), //Invisible
					UL([ //Visible only when CB is checked
						LI("? - show/hide keybinds"),
						LI("Home - select anchor"),
						LI("Up/down arrow - move to sibling"),
						LI("Left/right arrow - move to parent/first child"),
						LI("Enter - edit current element"),
						LI("1-6 - change tray"),
						LI("I - insert text above current element"),
						LI("A - add text after or inside current element"),
						LI("Q-U - add the corresponding tray element"),
						LI("Hold Shift to add to the 'otherwise'"),
					]),
				]),
			]),
		]),
		UL({className: "buttonbox"}, [
			LI(BUTTON({type: "button", id: "save_advanced"}, "Save")),
			LI(BUTTON({type: "button", className: "dialog_close"}, "Cancel")),
			LI(BUTTON({type: "button", id: "delete_advanced"}, "Delete?")),
			LI(BUTTON({type: "button", id: "invoke_command"}, "Run now")),
		]),
	]),
])));

//Ideally, files like command_gui.js should be able to reference this from the parent, or
//import it from ./command_editor, but that doesn't work too well. So we stash it onto window.
const updatehooks = [];
window.cmdedit_collections = {
	register(f) { //Call this to get notified when the collections are updated
		updatehooks.push(f);
		f(); //TODO: Only call f if we've received our first collections signal?
	},
	slash_commands: { }, //All magic commands that start with a slash, eg "/timeout", "/announceblue"
	builtins: { }, //All available builtins - functionality from the bot that commands can call on
	monitors: { }, //[channel] Map a monitor ID to its details
	pointsrewards: [], //[channel] List of all channel point rewards available
	voices: {0: "Bot's own voice"}, //[channel] Map a voice ID (Twitch user ID) to the description etc, for all authenticated voices
	specials: { }, //Specifications for specials. Has an entry for each relevant special, giving its description, provisions, etc.
};

ws_sync.register_callback(function cmdedit_update_collections(msg) {
	for (let key in msg) window.cmdedit_collections[key] = msg[key];
	updatehooks.forEach(f => f());
});

//Delay the import of command_gui until the above code has executed, because JS is stupid and overly-eagerly
//imports all modules. Thanks, JS. You're amazing.
//CJA 20251124: Can this be simplified, now that collections are dynamically loaded? If not, what more would it take?
let gui_load_message, gui_save_message, cls_load_message, cls_save_message;
async function getrenderers() {
	({gui_load_message, gui_save_message} = await import("$$static||command_gui.js$$"));
	({cls_load_message, cls_save_message} = await import("$$static||command_classic.js$$"));
}
if (document.readyState !== "loading") getrenderers();
else window.addEventListener("DOMContentLoaded", getrenderers);
//End arbitrarily messy code to do what smarter languages do automatically.
import {simpleconfirm} from "$$static||utils.js$$";
ws_sync.prefs_notify("cmd_defaulttab", tab => {
	if (tablist.some(t => t.toLowerCase() === tab)) defaulttab = tab;
});

const commands = { }; //Used to be exported. If anything is using this now, consider get_command() or all_commands() as a stop-gap but try to rework to avoid this.
export function get_command(id) {return commands[id];}
export function all_commands() {return commands;}
//Default basis generation handles specials (if in the registered collections) and commands. Can be overridden, but is also available as though subclassed.
export function get_command_basis(cmd) {
	const spec = window.cmdedit_collections.specials[cmd.id];
	if (spec) {
		set_content("#advanced_view h3", ["Edit special response ", CODE("!" + cmd.id.split("#")[0])]);
		return {
			type: "anchor_special",
			_provides: {"{username}": spec.originator, "{uid}": "ID of that person", ...spec.provisions},
			_desc: "Happens when: " + spec.desc,
			_shortdesc: spec.desc, //Needs to be even shorter though
		};
	}
	set_content("#advanced_view h3", ["Edit command ", INPUT({autocomplete: "off", id: "cmdname", value: "!" + cmd.id.split("#")[0]})]);
	return {type: "anchor_command"};
}
const config = {
	load_command: cmd => { },
	get_command_basis,
	//Replace this to save to somewhere other than the normal command collection
	save_command: (cmdname, original, response, language) => {
		ws_sync.send({cmd: "cmdedit_update", cmdname, original, response, language});
	},
};
export function cmd_configure(cfg) {
	Object.assign(config, cfg);
	if (typeof config.subscribe === "string") ws_sync.initmsg({cmd: "subscribe", type: "cmdedit", group: config.subscribe});
}

let cmd_editing = null, mode = "", cmd_id = "", cmd_basis = { }, mustard_editor = null;
function get_message_details() {
	switch (mode) {
		case "classic": return cls_save_message();
		case "graphical": return gui_save_message();
		case "mustard": return mustard_editor.getValue();
		case "raw": {
			let response;
			try {response = JSON.parse(DOM("#raw_text").value);}
			catch (e) {set_content("#raw_error", "JSON format error: " + e.message); return null;}
			set_content("#raw_error", "");
			return response;
		}
		case "": return null;
	}
}
function change_tab(tab) {
	let response = get_message_details();
	if (response) ws_sync.send({cmd: "cmdedit_validate", cmdname: "changetab_" + tab, response, language: mode === "mustard" ? "mustard" : ""});
	else select_tab(tab, cmd_editing);
}

//If we try to open either view before it's loaded, twiddle our thumbs for a while. (Can these be combined?)
function try_cls_load_message(basis, editing) {
	if (cls_load_message) return cls_load_message(basis, editing);
	setTimeout(try_cls_load_message, 0.025, basis, editing);
}
function try_gui_load_message(basis, editing) {
	if (gui_load_message) return gui_load_message(basis, editing);
	setTimeout(try_gui_load_message, 0.025, basis, editing);
}

function select_tab(tab, response) {
	mode = tab; cmd_editing = response;
	history.replaceState(null, "", "#" + cmd_id.replace("!", "") + "/" + tab);
	DOM("#command_frame").style.display = tab == "graphical" ? "block" : "none"; //Hack - hide and show the GUI rather than destroying and creating it.
	switch (tab) {
		case "classic": try_cls_load_message(cmd_basis, cmd_editing); break;
		case "graphical": {
			set_content("#command_details", "");
			try_gui_load_message(cmd_basis, cmd_editing);
			break;
		}
		case "mustard": {
			set_content("#command_details", [
				P([A({href: "https://rosuav.github.io/StilleBot/MustardScript"}, "MustardScript"), " is this bot's scripting language."]),
				DIV({style: "border: 1px solid black; padding: 0.25em;"},
					DIV({id: "mustardscript", style: "width: 900px; height: 500px;"}),
				),
			]);
			mustard_editor = window.ace.edit(DOM("#mustardscript"), {
				mode: "ace/mode/mustardscript",
				theme: "ace/theme/tomorrow",
				selectionStyle: "text",
				value: response,
			});
			mustard_editor.setOptions({enableBasicAutocompletion: true, enableSnippets: true});
			mustard_editor.completer.parentNode = DOM("#advanced_view");
			break;
		}
		case "raw": set_content("#command_details", [
			P("Copy and paste entire commands in JSON format. Make changes as desired!"),
			DIV({className: "error", id: "raw_error"}),
			DIV([BUTTON({className: "raw_view compact", type: "button"}, "Compact"),
				BUTTON({className: "raw_view pretty", type: "button"}, "Pretty-print")]),
			TEXTAREA({id: "raw_text", rows: 25, cols: 100}, JSON.stringify(cmd_editing)),
		]); break;
		default: set_content("#command_details", "Unknown tab " + tab);
	}
}
on("change", "#cmdviewtabset input", e => change_tab(e.match.value));
on("click", "#makedefault", e => ws_sync.send({cmd: "prefs_update", cmd_defaulttab: mode}));

export function open_advanced_view(cmd, tab) {
	mode = ""; cmd_id = cmd.id; cmd_basis = config.get_command_basis(cmd);
	config.load_command(cmd);
	if (!tablist.some(t => t.toLowerCase() === tab)) tab = defaulttab;
	DOM('[name="editor"][value="' + tab + '"]').checked = true;
	//Since we don't get MustardScript for any commands initially, loading into this mode
	//requires asking the server to enscriptify the command for us.
	if (tab === "mustard") ws_sync.send({cmd: "cmdedit_validate", cmdname: "changetab_" + tab, response: cmd});
	else select_tab(tab, cmd);
	DOM("#advanced_view").style.cssText = "";
	DOM("#advanced_view").showModal();
}

//Can't use on() for this as the event doesn't bubble
DOM("#advanced_view").addEventListener("close", () => history.replaceState(null, "", " "));

on("click", "#save_advanced", async e => {
	const info = get_message_details();
	document.getElementById("advanced_view").close();
	const el = DOM("#cmdname");
	config.save_command(el ? el.value : cmd_id, cmd_id, info, mode === "mustard" ? "mustard" : "");
});

on("click", "#delete_advanced", simpleconfirm("Delete this command?", e => {
	const info = get_message_details();
	config.save_command(cmd_id, null, "", "");
	DOM("#advanced_view").close();
	if (info.redemption) simpleconfirm("Also delete the corresponding channel point reward?",
		e => ws_sync.send({cmd: "cmdedit_deletereward", redemption: info.redemption})
	)(e);
}));

//TODO: Have a preferences control to disable confirmation
on("click", "#invoke_command", simpleconfirm("Run this command now?", e => {
	ws_sync.send({cmd: "cmdedit_execute", cmdname: cmd_id, response: get_message_details(), language: mode === "mustard" ? "mustard" : ""});
}));

on("click", ".raw_view", e => {
	let response = DOM("#raw_text").value;
	//Hack: """long text""" allows multiline text, Python-style. It can ONLY handle text.
	if (response.startsWith('"""')) {
		response = response.split('"""')[1].split("\n").map(l => l.trim()).filter(l => l !== "");
	}
	else try {response = JSON.parse(response);}
	catch (e) {set_content("#raw_error", "JSON format error: " + e.message); return;}
	set_content("#raw_error", "");
	DOM("#raw_text").value = JSON.stringify(response, null, e.match.classList.contains("pretty") ? 4 : 0);
});
ws_sync.register_callback(function cmdedit_validated(data) {
	if (data.cmdname.startsWith("changetab_")) select_tab(data.cmdname.replace("changetab_", ""), data.response);
});
ws_sync.register_callback(function cmdedit_changetab_failed(data) {
	//TODO: Report the error (which needs to be sent by the server)
	DOM('[name="editor"][value="' + mode + '"]').checked = true;
});

let pending_command = null;
if (location.hash && location.hash.includes("/")) pending_command = location.hash.slice(1).split("/", 2);

//Command summary view
export function scan_message(msg, msgstatus, parent, key) {
	if (typeof msg === "string") {
		if (msgstatus.replacetext) parent[key] = msgstatus.replacetext;
		if (msg === "") return null;
		return msg;
	}
	if (Array.isArray(msg)) {
		//Map recurse, filter out any empty strings or null returns.
		return [].concat(...msg.map((m,i) => scan_message(m, msgstatus, msg, i)).filter(m => m));
	}
	if (!msg || typeof msg !== "object") return null; //Not sure what this could mean, but we can't handle it. Probably a null entry or something.
	if (msg.dest === "/w") msgstatus.whisper = true;
	else if (msg.dest === "/reply") msgstatus.thread = true;
	else if (msg.dest) return null; //Anything with a special destination (eg Variable, Private Message) shouldn't be shown this way.
	if (msg.mode === "random" || msg.mode === "rotate" || msg.mode === "switch") msgstatus.oneof = true;
	//TODO maybe: Put some kind of adornment when msg.mode is "foreach"? Mode "wrap" doesn't need an adornment.
	if (msg.conditional && msg.conditional !== "cooldown") {
		//Combine both the branches of the conditional and, if there's only one thing
		//to say, assume we say that. (A conditional that sometimes suppresses, or a
		//cooldown, is considered to be just a message with flags.)
		const oth = scan_message(msg.otherwise, msgstatus, msg, "otherwise");
		msg = scan_message(msg.message, msgstatus, msg, "message");
		if (!msg || !oth) return msg || oth; //If either is missing, use the other. (Or null if both are, but that shouldn't happen.)
		//Both branches have text. Say that it'll be "one of" these.
		msgstatus.oneof = true;
		return [].concat(msg, oth);
	}
	return scan_message(msg.message, msgstatus, msg, "message");
}
export function publish_command(id, cmd) {
	if (!cmd) delete commands[id];
	else if (typeof cmd === "object" && cmd.id === id) commands[id] = cmd;
	else commands[id] = {id, message: cmd}; //If you pass just the executable part, wrap it up so we can reference it correctly.
	if (pending_command && id === pending_command[0]) {
		//const id = config.command_prefix + pending_command[0];
		//Let everything else finish loading before opening advanced view
		setTimeout(open_advanced_view, 0.025, commands[id], pending_command[1]);
		pending_command = null;
	}
}
ws_sync.register_callback(function cmdedit_publish_commands(msg) {
	if (msg.command_prefix && pending_command) pending_command[0] = msg.command_prefix + pending_command[0];
	for (let cmd of msg.commands) publish_command(cmd.id, cmd);
	if (pending_command && msg.command_prefix) {
		//For specials, it's possible for the pending_command to not actually be published,
		//since empty specials aren't saved. If the command prefix is blank, we're working
		//with regular commands (or their history, identified by UUID), and commands have
		//to exist to be popped up.
		setTimeout(open_advanced_view, 0.025, {id: pending_command[0], message: ""}, pending_command[1]);
	}
});

export function render_command(msg, prev, prefix) {
	//All commands are objects with (at a minimum) an id and a message.
	//A simple command is one which is non-conditional and has a single message. Anything
	//else is a non-simple command and will be non-editable in the table - it can only be
	//edited using the Advanced View popup.
	const response = [];
	let editid = msg.id;
	if (msg.alias_of) {
		response.push(CODE("Alias of !" + msg.alias_of));
		editid = msg.alias_of;
	}
	else {
		const msgstatus = { };
		let simpletext = scan_message(msg, msgstatus);
		//Special case (pun intended): A completely empty message (no flags or anything) can show up as empty.
		if (msg.message === "" && msg.id && Object.keys(msg).length === 2) simpletext = "";
		if (msgstatus.whisper) response.push(EM("Response will be whispered"), BR());
		if (msgstatus.oneof) response.push(EM("One of:"), BR());
		if (typeof simpletext === "string") response.push(INPUT({value: simpletext, className: "widetext"}));
		else if (!simpletext) response.push(CODE("(Special command, unable to summarize)")); //Not going to be common. Get some examples before rewording this.
		else simpletext.forEach(m => response.push(CODE(m), BR()));
	}
	return TR({"data-id": msg.id, "data-editid": editid}, [
		TD(CODE("!" + msg.id.split("#")[0])),
		TD([prefix, response]),
		TD(BUTTON({type: "button", className: "advview", title: "Open editor"}, "\u2699")),
	]);
}

on("click", "button.advview", e => {
	//Find the thing that identifies the command. It might report an edit ID, otherwise use the ID.
	//Note that this isn't the same as e.match.closest_data("editid") || e.match.closest_data("id")
	//if there is a narrower element with an ID but not an edit ID.
	const el = e.match.closest("[data-id]");
	const id = el.dataset.editid || el.dataset.id;
	open_advanced_view(commands[id] || {id, message: ""});
});
on("input", "tr[data-id] input", e => e.match.closest("tr").classList.add("dirty"));
on("click", "#saveall", e => {
	e.preventDefault();
	document.querySelectorAll("tr.dirty[data-id]").forEach(tr => {
		const msg = tr.querySelector("input").value;
		if (!msg.length) {
			config.save_command(tr.dataset.id, null, "", "");
			return;
		}
		//Take a copy of the original command (we're going to JSON-encode it anyway, so this should
		//be safe) and inject the new message text into it.
		let response = JSON.parse(JSON.stringify(commands[tr.dataset.id] || ""));
		if (typeof response === "string") response = msg;
		else scan_message(response, {replacetext: msg});
		config.save_command(tr.dataset.id, null, response, "");
		//Note that the dirty flag is not reset. A successful update will trigger
		//a broadcast message which, when it reaches us, will rerender the command
		//completely, thus effectively resetting dirty.
	});
});

//Syntax highlighting configuration for the Ace editor
define("ace/mode/mustardscript", function(require, exports, module) {
	var oop = require("ace/lib/oop");
	var TextMode = require("ace/mode/text").Mode;
	var TextHighlightRules = require("ace/mode/text_highlight_rules").TextHighlightRules;
	var TokenIterator = require("ace/token_iterator").TokenIterator;

	function MustardScriptHighlightRules() {
		this.$rules = {
			start: [
				{token: "keyword.operator", regex: /[-=~+(),]+/},
				{token: "string.double", regex: /"/, next: "string"},
				{token: "keyword.control", regex: /if|else|in|test|try|catch|cooldown/},
				{
					regex: /[a-zA-Z0-9_]+/,
					token: function(n) {
						if (window.cmdedit_collections.builtins[n]) return "constant.language";
						if (n[0] >= '0' && n[0] <= '9') {
							//If it begins with a digit, it's a number, but then
							//it's not allowed to have ANY non-digits.
							if (/^\d+$/.test(n)) return "constant.numeric";
							else return "invalid.illegal";
						}
						return "support.type";
					},
				},
				{token: "comment.line.double-slash", regex: /\/\/[^\n]*/},
				{token: "variable", regex: /\$[A-Za-z0-9*?:]+\$/},
				{token: "invalid.illegal", regex: /\$\S+/},
				{defaultToken: "text"},
			],
			string: [
				{token: "string.double", regex: /\\"/}, //Escaped quote - don't end the string yet
				{token: "string.double", regex: /"/, next: "start"}, //End of quoted string
				{token: "variable", regex: /\$[A-Za-z0-9*?:|_]*\$/},
				{token: "variable", regex: /{[A-Za-z0-9*?|_.]+}/},
				{token: "invalid.illegal", regex: /\$[^\s"]+/},
				{token: "invalid.illegal", regex: /{[^\s"]+/},
				{defaultToken: "string.double"},
			],
		};
	}
	oop.inherits(MustardScriptHighlightRules, TextHighlightRules);

	function Mode() {
		this.HighlightRules = MustardScriptHighlightRules;
	};
	oop.inherits(Mode, TextMode);
	exports.Mode = Mode;

	//Also configure autocomplete for Ctrl-Space
	//Call the callback with null and an array of these: https://github.com/ajaxorg/ace/blob/master/src/autocomplete.js#L20
	function getCompletions(editor, session, pos, prefix, callback) {
		//The given prefix isn't necessarily enough context to figure out what to do.
		//For now we assume that all our context can be found in the line the cursor's on,
		//thus we do not go to the effort of full syntactic parsing.
		const line = session.getLine(pos.row).slice(0, pos.column);
		let keyword = line, mode = "start", func = null;
		//First, let's try to figure out what context we're in.
		let ctx = null, ctxstart;
		const iter = new TokenIterator(session, pos.row, 0);
		for (let tok = iter.getCurrentToken(); tok; tok = iter.stepForward()) {
			const start = iter.getCurrentTokenColumn();
			if (start >= pos.column) break;
			ctx = tok; ctxstart = start;
			//If you have a recognized builtin, grab it and all subsequent tokens
			//and use them for checking. (If you have multiple builtins on the same
			//line, throw away previous ones and start over. Function calls cannot
			//be nested.)
			if (tok.type === "constant.language") func = {name: tok.value, params: []};
			else if (func && tok.type === "keyword.operator") {
				if (tok.value.includes(")")) func = null;
				else if (tok.value.includes("(")) func.params = [""];
				else if (tok.value.includes(",")) func.params.push("");
			}
			//Where a parameter looks to be a simple string, retain it, as it may
			//govern future params.
			else if (func && tok.type === "string.double" && tok.value[0] === '"' && tok.value[tok.value.length - 1] === '"')
				func.params[func.params.length - 1] = tok.value.slice(1, -1);
		}
		if (func) {
			console.log("Func!", func);
			const blt = window.cmdedit_collections.builtins[func.name];
			let params = blt.param, idx = 0;
			for (let arg = 0; arg < func.params.length - 1; ++arg) {
				let curarg = func.params[arg];
				const param = params[idx++];
				if (typeof param === "object") {
					const validator = window.builtin_validators[param["\0"] || ""];
					if (validator?.get_governor) curarg = validator.get_governor(curarg);
					//TODO: What if the key is eg "extend=Extend"?
					params = param[curarg] || [];
					idx = 0;
				}
			}
			//The last parameter is the one we're currently in. Tab complete it.
			const param = params[idx];
			console.log("LAST PARAM", param);
			if (typeof param === "object") {
				const validator = window.builtin_validators[param["\0"] || ""];
				if (validator?.tab_complete) return callback(null, validator.tab_complete());
				let values = Object.keys(param).filter(k => k !== "" && k !== "\0");
				//FIXME: If you don't yet have an open quote, provide one. Ditto close quote.
				//Can we purge any other text from the current arg, replacing it with the selection?
				return callback(null, values.map(v => ({value: v, score: 1000, meta: param[""] || "Parameter"})));
			}
			//If it's a string or number, there's not a lot to tab complete.
			//Can we instead provide some docos?
			return callback(null, []);
		}
		if (ctx) {
			keyword = ctx.value.slice(0, pos.column - ctxstart);
			console.log("Get completions", keyword, ctx);
			//Choose a completion mode based on the syntax highlighting type of this token.
			switch (ctx.type) {
				case "variable":
				case "invalid.illegal": //Invalid tokens are incomplete variable references
					mode = "variable"; break;
				case "string.double":
					//Inside a string, tab-complete variables, but ignore any previous word.
					//eg if you type "asdf" and then hit Ctrl-Space before the close quote,
					//it should suggest things like "asdf{result}" based on context.
					mode = "variable"; keyword = ""; break;
				case "support.type": //TODO: If prefixed with "#" eg "#access", complete attributes instead
				case "constant.language":
					mode = "builtin"; break;
				//If unknown, leave it at "start" for default handling.
			}
		}
		let completions = [];
		switch (mode) {
			case "builtin": completions = Object.keys(window.cmdedit_collections.builtins); break;
			//TODO: Code up the rest of the <...> owl.
		}
		callback(null, completions.map(c => ({value: c, score: 1000, meta: mode})));
	}
	require("ace/ext/language_tools").addCompleter({getCompletions});
});
