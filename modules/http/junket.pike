inherit http_endpoint;

__async__ void confirm_conduit_active() {
	//Wait a bit, then see if the conduit's active. If it isn't, scream.
	//If that doesn't work? Maybe we need to activate ourselves.
	mapping resp = await(twitch_api_request("https://api.twitch.tv/helix/eventsub/conduits/shards?conduit_id=" + G->G->condid, ([]), (["authtype": "app"])));
	werror("Pre-check, conduit status %O\n", resp->data);
	sleep(5);
	resp = await(twitch_api_request("https://api.twitch.tv/helix/eventsub/conduits/shards?conduit_id=" + G->G->condid, ([]), (["authtype": "app"])));
	werror("Post-check, conduit status %O\n", resp->data);
}

__async__ void hook_conduitbroken(mapping|array data) {
	werror("Conduit broken! %O\n", data); //Probably a non-event if we're active??
	Stdio.append_file("conduit_reconnect.log", sprintf("%sJUNKET CONDUIT BROKEN: %O\n", ctime(time()), data));
	if (is_active_bot()) G->G->setup_conduit();
	else if (string other = get_active_bot()) {
		//Forward the request to the other bot.
		//Note that the notification itself gives no feedback. So we wait a few seconds,
		//then check to see if the conduit is now active.
		G->G->DB->query_rw(sprintf("notify \"stillebot.conduit_broken\", '%s for %s'", G->G->instance_config->local_address || "unknown", other));
		confirm_conduit_active();
	}
	else if (G->G->emergency) G->G->emergency();
	else werror("CONDUIT LOST ON INACTIVE BOT, NO RECOURSE\n"); //Should only happen in a crisis situation eg main bot down, standby not yet promoted
}

__async__ void hook_authrevoked(mapping data) {
	//In case the request was forged, don't trust it in any way, just do a recheck of
	//the user's credentials.
	int userid = (int)data->user_id;
	if (!userid) return;
	mapping cred = G->G->user_credentials[userid];
	if (!cred) return; //Probably already threw them away, maybe we got a double notification
	mixed resp = await(twitch_api_request("https://id.twitch.tv/oauth2/validate",
		(["Authorization": "Bearer " + cred->token])));
	//If the authentication has been completely revoked, we no longer have a valid token.
	//This is signalled by status 401 "Unauthorized", which notably is NOT sent as an
	//HTTP status code, and so we do not receive an exception.
	if (resp->status == 401) {
		await(G->G->DB->delete_user_credentials(userid));
		//Go through all HTTP sessions and delete those that belong to this user.
		//If you've revoked the bot's permission to know who you are, then you must
		//be logged out in all sessions.
		//FIXME: Since sessions are stored in Postgres as byte arrays (not JSON),
		//and there's no dedicated field for the user ID, this will be a pain. May
		//need to first migrate them to JSON.
		return;
	}
	array scopes = sort(resp->scopes || ({ }));
	if (cred->scopes * " " != scopes * " ") {
		cred->scopes = scopes;
		cred->validated = 0; //Force an update
	}
	if (cred->validated < time() - 604800) { //Save back to the database only if it was >1 week old, or of course if the scopes have changed.
		cred->validated = time();
		await(G->G->DB->save_user_credentials(cred));
	}
}

//Not retained or transferred; is only used to check donations within 60 seconds, so they will
//quietly expire before there's any need for concern.
multiset(string) seen_tiltify_donations = (<>);
__async__ void tiltify_public_direct_fact_updated(mapping cfg, mapping body) {
	string id = body->data->?id;
	if (!id) return; //Might be a test event - they don't associate with specific campaigns
	//I don't seem to get the donation_updated signal, so instead, we query the donations,
	//and pick out the most recent.
	//TODO maybe: Cache the auth, since it should last for a little while (not sure how long exactly)
	mapping auth = Standards.JSON.decode_utf8(await(Protocols.HTTP.Promise.post_url(
		"https://v5api.tiltify.com/oauth/token",
		Protocols.HTTP.Promise.Arguments((["headers": ([
			"Content-Type": "application/json",
		]), "data": Standards.JSON.encode(([
			"grant_type": "client_credentials",
			"client_id": cfg->clientid,
			"client_secret": cfg->clientsecret,
		]))]))
	))->get());
	//To get the most recent donation(s), we look at when the message was sent to us, back off by one minute,
	//and get all donations since then.
	//TODO: What about refunds etc? Matched donos? It may be necessary to have the !!charity special also
	//receive the current amount_raised, and be able to state that there is NO recent donation. That way, a
	//goal bar could be bound to the actual amount, while still advancing correctly when there's a donation.
	object ts = time_from_iso(body->meta->generated_at)->add(-60, Calendar.ISO.Second);
	string start = replace(ts->format_xtime(), " ", "T") + "Z";
	mapping donos = Standards.JSON.decode_utf8(await(Protocols.HTTP.Promise.get_url(
		"https://v5api.tiltify.com/api/public/campaigns/" + id + "/donations?completed_after=" + start,
		Protocols.HTTP.Promise.Arguments((["headers": ([
			"Authorization": "Bearer " + auth->access_token,
		])]))
	))->get());
	if (!sizeof(donos->data || ({ }))) return;
	foreach (cfg->tracked_campaigns[?id] || ({ }), int chanid) {
		//mapping tf = await(G->G->DB->load_config(chanid, "tiltify"));
		object channel = G->G->irc->id[chanid]; if (!channel) continue;
		foreach (donos->data, mapping dono) {
			if (seen_tiltify_donations[dono->id]) continue;
			seen_tiltify_donations[dono->id] = 1;
			mapping person = (["user": dono->donor_name]);
			catch {
				mapping p = await(get_user_info(dono->donor_name, "login"));
				person = (["user": p->login, "displayname": p->display_name, "uid": (int)p->id]);
			}; //If error, just keep the stub.
			string amt = dono->amount->value;
			if (has_suffix(amt, ".00")) amt -= ".00";
			channel->trigger_special("!charity", person, ([
				"{platform}": "tiltify",
				"{amount}": amt + " " + dono->amount->currency,
				"{donorname}": dono->donor_name,
			]));
		}
	}
}

__async__ string|mapping(string:mixed) http_request(Protocols.HTTP.Server.Request req) {
	//Hack: Using this for Google oauth for the timebeing. Should probably put that over onto /authenticate instead.
	if (req->variables->code && has_value(req->variables->scope || "??", "https://www.googleapis.com/auth/")) {
		mapping state = m_delete(G->G->google_logins_pending, req->variables->state);
		if (!state || state->time < time() - 86400) return redirect("/c/calendar");
		mapping cred = await(G->G->DB->load_config(0, "googlecredentials"));
		object res = await(Protocols.HTTP.Promise.post_url("https://oauth2.googleapis.com/token",
			Protocols.HTTP.Promise.Arguments((["headers": ([
				"Content-Type": "application/json; charset=utf-8",
			]), "data": Standards.JSON.encode(([
				"client_id": cred->client_id,
				"client_secret": cred->client_secret,
				"code": req->variables->code,
				"grant_type": "authorization_code",
				"redirect_uri": state->redirect_uri,
			]))]))
		));
		mapping oauth = Standards.JSON.decode_utf8(res->get());
		//TODO: Decode the id token (a JWT) rather than doing another query, should be faster.
		//Note that the id token is absent unless we request the same scope that lets us do the
		//query, so there's no difference in permissions requested.
		res = await(Protocols.HTTP.Promise.get_url("https://people.googleapis.com/v1/people/me?personFields=names,photos",
			Protocols.HTTP.Promise.Arguments((["headers": ([
				"Authorization": "Bearer " + oauth->access_token,
			])]))
		));
		mapping profile = Standards.JSON.decode_utf8(res->get());
		G->G->DB->mutate_config(state->channel, "calendar") { mapping cfg = __ARGS__[0];
			if (!cfg->oauth) cfg->oauth = ([]);
			cfg->oauth |= oauth; //Keep anything previously stored, such as a refresh token
			//Thank you for coming on such short notice (one hour).
			//That's okay, I tend to be bad at predicting deaths too.
			cfg->oauth->expires = time() + oauth->expires_in; //Predicted time of death.
			cfg->google_id = profile->resourceName; //User ID prefixed with "people/"
			catch {cfg->google_name = profile->names[0]->unstructuredName;};
			catch {cfg->google_profile_pic = profile->photos[0]->url;};
		};
		//Redirecting back to the calendar page probably means people will have two tabs open.
		//Probably not worth the hassle though. They can always close this one anyway.
		return redirect("/c/calendar");
	}
	if (string sig = req->request_headers["x-tiltify-signature"]) {
		if (string other = req->request_type == "POST" && !is_active_bot() && get_active_bot()) {
			//As per the equivalent handling in chan_integrations. Note that the URL cannot specify the
			//channel, as there's only one endpoint for all of Tiltify.
			constant headers = (<"x-tiltify-signature", "x-tiltify-timestamp", "content-type">);
			werror("Forwarding Tiltify webhook...\n");
			Concurrent.Future fwd = Protocols.HTTP.Promise.post_url("https://" + other + req->not_query,
				Protocols.HTTP.Promise.Arguments((["headers": req->request_headers & headers, "data": req->body_raw])));
			return "Passing it along.";
		}
		string ts = req->request_headers["x-tiltify-timestamp"];
		mapping cfg = await(G->G->DB->load_config(0, "tiltify"));
		object signer = Crypto.SHA256.HMAC(cfg->signingid || "");
		werror("Got a Tiltify webhook, checking sig...\n");
		if (sig != MIME.encode_base64(signer(ts + "." + req->body_raw)))
			return (["error": 418, "data": "My teapot thinks your signature is wrong."]);
		mapping body = Standards.JSON.decode_utf8(req->body_raw);
		werror("Signature verified!\n%O\n", body);
		string event = body->meta->?event_type;
		if (!event) return "Unknown event type";
		if (function f = this["tiltify_" + replace(event, ":", "_")]) f(cfg, body);
		return "Thanks!";
	}
	function|zero handler;
	foreach (indices(this), string func)
		if (has_prefix(func, "hook_") && req->variables[func - "hook_"]) handler = this[func];
	if (!handler) return 0;
	if (req->request_headers["twitch-eventsub-message-type"] == "webhook_callback_verification") {
		mixed body = Standards.JSON.decode_utf8(req->body_raw);
		if (!mappingp(body) || !stringp(body->challenge)) return (["error": 400, "data": "Unrecognized body type"]);
		return (["data": body->challenge]);
	}
	if (req->body_raw == "" || !has_prefix(req->request_headers["content-type"], "application/json")) return 0;
	//It's probably safe to assume that any message sent by Twitch is in UTF-8.
	//So we verify the signature, and then trust the rest. Also, we assume that
	//Twitch is using a sha256 HMAC; if they ever change that (eg sha512 etc),
	//the signatures will just start failing.
	string msgid = req->request_headers["twitch-eventsub-message-id"];
	string ts = req->request_headers["twitch-eventsub-message-timestamp"];
	string sig = req->request_headers["twitch-eventsub-message-signature"];
	mapping secrets = await(G->G->DB->load_config(0, "eventhook_secret"));
	string secret = secrets[G->G->instance_config->local_address];
	object signer = Crypto.SHA256.HMAC(secret);
	if (sig != "sha256=" + String.string2hex(signer(msgid + ts + req->body_raw)))
		return (["error": 418, "data": "My teapot thinks your signature is wrong."]);
	mixed body = Standards.JSON.decode_utf8(req->body_raw);
	array|mapping data = mappingp(body) && body->event;
	if (!data) return (["error": 400, "data": "Unrecognized body type"]);
	handler(data);
	return (["data": "PRAD"]);
}
