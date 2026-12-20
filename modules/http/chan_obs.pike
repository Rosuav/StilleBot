inherit http_websocket;
inherit builtin_command;
inherit annotated;

/* TODO maybe: More event signals from OBS (other than scene changes)

Broadcaster specifies additional events by name. Front end uses addEventListener
as per the current obsSceneChanged event.

See https://github.com/obsproject/obs-browser?tab=readme-ov-file#available-events

Would be nice to have a way to show recent events to the broadcaster, with their
full provisions. OBS doesn't seem to document the event details.
*/

constant markdown = #"# OBS Studio Integration

To enable integration, add [this page](obs?key=loading :#obslink) to OBS as a browser source,
and in the properties, grant Page Permissions 'Advanced Access', and ensure that 'shutdown source
when not visible' is *not* selected. Note that the page itself has no visual content, and can be
placed on any scene.

Need to reset the key? [Reset key](:#resetkey) will disable any previous link and make a new one.

Once the page is active, you can respond to [scene change](:.advview data-id=obsSceneChanged) and
potentially other events.
";

constant builtin_name = "OBS Studio";
constant builtin_description = "Manage OBS Studio";
constant builtin_param = ({
	([
		"\0": "Action",
		"Status": ({ }),
		"Get scene": ({ }),
		"Switch scene": ({"Scene"}),
	]),
});
constant OLD_vars_provided = ([
	"{scenename}": "Current scene name (get/switch scene)",
	"{streaming}": "1 if streaming, 0 if not (status)",
	"{recording}": "1 if recording, 0 if not (status)",
]);
constant vars_provided = ({
	([
		"Status": ([
			"{streaming}": "1 if streaming, 0 if not",
			"{recording}": "1 if recording, 0 if not",
		]),
		"Get scene": ([
			"{scenename}": "Current scene name (get/switch scene)",
		]),
		"Switch scene": ([
			"{scenename}": "Current scene name (get/switch scene)",
		]),
	]),
});
constant OBS_CLIENT_CODE_VERSION = 1; //If this changes, the front end will reload itself.

@retain: mapping obsstudio_inflight_messages = ([]);
__async__ mapping send_obs_signal(object channel, mapping msg) {
	mapping cfg = await(G->G->DB->load_config(channel->userid, "obsstudio"));
	string grp = cfg->nonce + "#" + channel->userid;
	array socks = websocket_groups[grp] || ({ });
	if (!sizeof(socks)) error("Not connected to OBS");
	msg->key = String.string2hex(random_string(6));
	object prom = obsstudio_inflight_messages[msg->key] = Concurrent.Promise();
	socks->send_text(Standards.JSON.encode(msg, 4));
	mapping resp;
	mixed ex = catch {resp = await(prom->future()->timeout(5));}; //Five seconds should be enough for a response. Otherwise assume the other end is gone.
	m_delete(obsstudio_inflight_messages, msg->key); //Ensure that we never both fail and succeed
	if (ex) throw(ex);
	if (!mappingp(resp)) error("Bad response from OBS");
	if (resp->error) error("Unable to signal OBS: " + resp->error);
	return resp;
}

__async__ mapping perform_builtin(object channel, mapping person, array param, mapping cfg) {
	switch (param[0]) {
		case "Status": {
			mapping info = await(send_obs_signal(channel, (["cmd": "get_status"])));
			//Also available, if of interest: recordingPaused, replaybuffer, virtualcam
			return ([
				"{streaming}": (string)(int)info->streaming,
				"{recording}": (string)(int)info->recording,
			]);
		}
		case "Get scene": {
			mapping info = await(send_obs_signal(channel, (["cmd": "get_scene"])));
			return (["{scenename}": (string)info->scenename]);
		}
		case "Switch scene": {
			mapping info = await(send_obs_signal(channel, (["cmd": "set_scene", "scenename": param[1]])));
			return (["{scenename}": (string)info->scenename]);
		}
		default: error("Unknown subcommand"); //Shouldn't happen if using the GUI to edit commands
	}
}

__async__ mapping(string:mixed) http_request(Protocols.HTTP.Server.Request req) {
	mapping cfg = await(G->G->DB->load_config(req->misc->channel->userid, "obsstudio"));
	if (string nonce = req->variables->key) {
		if (nonce != cfg->nonce) return 0;
		return render_template("monitor.html", ([
			"vars": (["ws_type": ws_type, "ws_group": nonce + "#" + req->misc->channel->userid, "ws_code": "obs", "code_version": OBS_CLIENT_CODE_VERSION]),
			"styles": "",
			"title": "Mustard Mine-OBS integration",
		]));
	}
	if (!await(modprobe(req))) {
		if (req->misc->session->user) return render(req, req->misc->chaninfo | ([
			"notmodmsg": "You're logged in, but you're not a recognized mod. Please say something in chat so I can see your sword.",
			"blank": "",
			"notmod2": "Functionality on this page will be activated for mods (and broadcaster) only.",
		]));
		return render_template("login.md", (["msg": "moderator privileges"]) | req->misc->chaninfo);
	}
	if (!cfg->nonce) {
		cfg->nonce = String.string2hex(random_string(8));
		G->G->DB->save_config(req->misc->channel->userid, "obsstudio", cfg);
		//Should we send_updates_all? It's unlikely there'll be any clients.
	}
	return render(req, ([
		"vars": (["ws_group": ""]),
	]) | req->misc->chaninfo);
}

bool need_mod(string grp) {return grp == "";}
__async__ mapping get_chan_state(object channel, string grp, string|void id) {
	mapping cfg = await(G->G->DB->load_config(channel->userid, "obsstudio"));
	if (grp != "" && grp != cfg->nonce) return 0;
	if (grp == "") return ([
		"nonce": cfg->nonce,
		"events": cfg->events,
	]);
	return (["version": OBS_CLIENT_CODE_VERSION]);
}

__async__ void wscmd_resetkey(object channel, mapping(string:mixed) conn, mapping(string:mixed) msg) {
	if (conn->group != "#" + channel->userid) return;
	string prevnonce;
	await(G->G->DB->mutate_config(channel->userid, "obsstudio") {
		prevnonce = __ARGS__[0]->nonce;
		__ARGS__[0]->nonce = String.string2hex(random_string(8));
	});
	send_updates_all(channel, "");
	//TODO: Kick anything from prevnonce so they aren't left hanging uselessly
}

__async__ void wscmd_set_action(object channel, mapping(string:mixed) conn, mapping(string:mixed) msg) {
	if (conn->group != "#" + channel->userid) return;
	if (!stringp(msg->event)) return;
	array valid = G->G->cmdmgr->validate_command(channel, "", msg->event, msg->response, ([
		"language": msg->language == "mustard" ? "mustard" : ""
	]));
	if (!valid) return;
	await(G->G->DB->mutate_config(channel->userid, "obsstudio") {mapping cfg = __ARGS__[0];
		if (!cfg->events) cfg->events = ([]);
		if (valid[2] == "") m_delete(cfg->events, msg->event);
		else cfg->events[msg->event] = valid[2];
	});
	//Push out just the event that changed; but notably, send it even if the event
	//just got deleted (with a blank response in that case).
	send_updates_all(channel, "", (["events": ([msg->event: valid[2]])]));
}

__async__ void wscmd_event(object channel, mapping(string:mixed) conn, mapping(string:mixed) msg) {
	mapping cfg = await(G->G->DB->load_config(channel->userid, "obsstudio"));
	if (conn->group != cfg->nonce + "#" + channel->userid) return;
	echoable_message resp = cfg->events[?msg->type];
	if (!resp) return;
	mapping prov = (["{event}": msg->event]);
	foreach (msg->detail; string key; mixed val) {
		if (stringp(val) || intp(val) || floatp(val)) prov["{" + key + "}"] = (string)val;
		//What about other types? Are they worth keeping?
	}
	G->G->irc->id[channel->userid]->send(0, resp, prov);
}

__async__ void wscmd_logme(object channel, mapping(string:mixed) conn, mapping(string:mixed) msg) {
	mapping cfg = await(G->G->DB->load_config(channel->userid, "obsstudio"));
	if (conn->group != cfg->nonce + "#" + channel->userid) return;
	werror("OBS LOGME: %O\n", msg);
}

__async__ void wscmd_response(object channel, mapping(string:mixed) conn, mapping(string:mixed) msg) {
	mapping cfg = await(G->G->DB->load_config(channel->userid, "obsstudio"));
	if (conn->group != cfg->nonce + "#" + channel->userid) return;
	object prom = m_delete(obsstudio_inflight_messages, msg->key);
	if (!prom) return; //Other end has given up on us
	prom->success(msg);
}

protected void create(string name) {
	::create(name);
	//Whenever the version number changes, push it out to all clients so they reload.
	if (G->G->OBS_CLIENT_CODE_VERSION != OBS_CLIENT_CODE_VERSION)
		broadcast((["version": G->G->OBS_CLIENT_CODE_VERSION = OBS_CLIENT_CODE_VERSION]));
}
