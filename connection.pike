inherit hook;
inherit irc_callback;
inherit annotated;
inherit transferrable;

mapping simple_regex_cache = ([]); //Emptied on code reload.
object substitutions = Regexp.PCRE2("(\\$ *[*?A-Za-z0-9|:.]* *\\$)|({ *[A-Za-z0-9_@|.]+ *})");
//object trailing_digits = Regexp.SimpleRegexp("^(.*[^0-9])([0-9]+)$"); //Match any base name followed by digits. Not currently used.
constant messagetypes = ({"PRIVMSG", "NOTICE", "WHISPER", "USERNOTICE", "CLEARMSG", "CLEARCHAT", "USERSTATE"});
mapping irc_connections = ([]); //Not persisted across code reloads, but will be repopulated (after checks) from the connection_cache.
@retain: mapping channelcolor = ([]);
@retain: mapping cooldown_timeout = ([]);
@retain: mapping stream_reset_counter = ([]); //Incremented when the stream resets.
int(1bit) is_active; //Cache of is_active_bot() since we need to check it freuqently.
Concurrent.Promise|zero reconnection_in_progress; //If non-null, we're reconnecting
@retain: mapping(int:array) stream_reset_messages = ([]); //Map channel ID to array of echoable_messages and their contexts

constant badge_aliases = ([ //Fold a few badges together, and give shorthands for others
	"broadcaster": "_mod", "moderator": "_mod", "staff": "_mod", "lead_moderator": "_mod",
	"subscriber": "_sub", "founder": "_sub", //Founders (the first 10 or 25 subs) have a special badge.
]);
//Go through a message's parameters/tags to get the info about the person
//There may be some non-person info gathered into here too, just for
//convenience; in fact, the name "person" here is kinda orphanned. (Tragic.)
mapping(string:mixed) gather_person_info_irc(mapping params, string msg) {
	string user = params->login || params->user;
	mapping ret = (["user": user]);
	if (params->user_id && user) //Should always be the case
	{
		ret->uid = (int)params->user_id;
		notice_user_name(user, params->user_id);
	}
	ret->displayname = params->display_name || user;
	ret->msgid = params->id;
	ret->badges = ([]);
	if (params->badges) foreach (params->badges / ",", string badge) if (badge != "") {
		sscanf(badge, "%s/%d", badge, int status);
		ret->badges[badge] = status;
		if (string flag = badge_aliases[badge]) ret->badges[flag] = status;
	}
	if (params->emotes)
	{
		ret->emotes = ({ });
		foreach (params->emotes / "/", string emote) if (emote != "")
		{
			sscanf(emote, "%s:%s", string id, string pos);
			foreach (pos / ",", string p) {
				sscanf(p, "%d-%d", int start, int end);
				if (end < start) continue; //Shouldn't happen (probably a parse failure)
				ret->emotes += ({({id, start, end})});
			}
		}
		//Also list all cheer emotes as emotes
		int ofs = 0;
		foreach (msg / " ", string word) {
			//4Head is the only cheeremote with non-alphabetics in the prefix.
			//Since we don't want to misparse "4head4000", we special-case it
			//by accepting a 4 at the start of the letters (but nowhere else).
			sscanf(word, "%[4]%[A-Za-z]%[0-9]%s", string four, string letters, string digits, string blank);
			mapping cheerinfo = G->G->cheeremotes[lower_case(four + letters)];
			if (cheerinfo && digits != "" && digits != "0" && blank == "") {
				//Synthesize an emote ID with a leading slash so we know that
				//it can't be a normal emote. This may cause some broken images,
				//but it should at least allow cheeremotes to be suppressed with
				//other emotes.
				ret->emotes += ({({"/" + cheerinfo->prefix + "/" + digits, ofs, ofs + sizeof(word) - 1})});
			}
			ofs += sizeof(word) + 1;
		}
		sort(ret->emotes[*][1], ret->emotes); //Sort the emotes by start position
	}
	if (int bits = (int)params->bits) ret->bits = bits;
	//ret->raw = params; //For testing
	return ret;
}

mapping(string:mixed) gather_person_info_eventsub(mapping data) {
	mapping ret = (["user": data->chatter_user_login]);
	ret->uid = (int)(data->chatter_user_id || 0);
	notice_user_name(data->chatter_user_login, data->chatter_user_id);
	ret->displayname = data->chatter_user_name;
	ret->msgid = data->message_id;
	ret->badges = ([]);
	foreach (data->badges || ({ }), mapping badge) {
		string id = badge->id; if (id == "0") id = "1"; //We use 0 as false, so for those, just use 1 instead.
		ret->badges[badge->set_id] = id;
		if (string flag = badge_aliases[badge->set_id]) ret->badges[flag] = id;
	}
	if (data->message->fragments) ret->fragments = data->message->fragments;
	//ret->raw = data; //For testing
	return ret;
}

//May receive up to three parameters: the value to be formatted, the default (which can be a parameter),
//and the channel object
mapping(string:function(string:string)) text_filters = ([
	"time_hms": lambda(string tm) {return describe_time_short((int)tm);},
	"time_english": lambda(string tm) {return describe_time((int)tm);},
	"date_dmy": lambda(string tm, string dflt, object channel) {
		object ts = Calendar.Gregorian.Second("unix", (int)tm);
		if (string tz = channel->config->timezone) ts = ts->set_timezone(tz) || ts;
		return sprintf("%d %s %d", ts->month_day(), ts->month_name(), ts->year_no());
	},
	"upper": upper_case, "lower": lower_case,
	"money": lambda(string cents) {
		int c = (int)cents;
		if (c % 100) return sprintf("$%d.%02d", c / 100, c % 100);
		return "$" + (c / 100);
	},
	"scale": lambda(string n, string dflt) {
		if (has_value(dflt, '.')) return (string)((float)n / (float)dflt);
		return (string)((int)n / (int)dflt);
	},
]);

@create_hook:
constant allmsgs = ({"object channel", "mapping person", "string msg"});
@create_hook:
constant subscription = ({"object channel", "string type", "mapping person", "string tier", "int qty", "mapping extra", "string msg"});
@create_hook:
constant cheer = ({"object channel", "mapping person", "int bits", "mapping extra", "string msg"});
@create_hook:
constant deletemsg = ({"object channel", "string target", "string msgid"});
@create_hook:
constant deletemsgs = ({"object channel", "string target"});

__async__ void voice_enable(string voiceid, string chan, mapping|void tags) {
	if (reconnection_in_progress) {
		//During reconnection, attempting to establish an IRC connection for a voice
		//results in stuff getting stuck. Waiting for reconnection plus another 11
		//seconds seems to get around it, suggesting that this is related to the
		//rate limiting that is imposed on IRC; however, simply making the rate limit
		//apply across all users (instead of being per-user as is documented) doesn't
		//solve it. For now, this will do, since things aren't getting stuck and the
		//delay is at most a minute or two; ultimately, IRC connections are going to
		//be less and less relevant, and when the primary connection no longer needs
		//to join every single channel, the delay will max out at maybe 20s.
		werror("Waiting to enable voice %O...\n", voiceid);
		await(reconnection_in_progress->future());
		werror("Success signalled, waiting another 11s...\n");
		sleep(11);
	}
	mapping tok = G->G->user_credentials[(int)voiceid];
	werror("Connecting to voice %O...\n", voiceid);
	object conn = await(irc_connect(([
		"user": tok->login, "pass": "oauth:" + tok->token,
		"voiceid": voiceid, //Triggers auto-cleanup when the voice is no longer in use
		"capabilities": ({"commands"}),
	])));
	werror("Voice %O connected, sending to channel %O\n", voiceid, chan);
	array msgs = irc_connections[voiceid]; //Note that the queue may be added to while we're connecting.
	if (!arrayp(msgs)) {conn->queueclose(); return;} //We've been kicked for auth change. Ignore it.
	irc_connections[voiceid] = conn;
	conn->yes_reconnect(); //Mark that we need this connection
	conn->send(chan, msgs[*], tags);
	conn->enqueue(conn->no_reconnect); //Once everything's sent, it's okay to disconnect
}

string subtier_irc_to_eventsub(string plan) {return plan == "Prime" ? "1000" : plan;}

@create_hook:
constant variable_changed = ({"object channel", "string varname", "string newval"});

constant raided = special_trigger("!raided", "Another broadcaster raided you", "The raiding broadcaster", "viewers", "Stream support");
constant trig_sub = special_trigger("!sub", "Someone subscribes for the first time", "The subscriber", "tier, multimonth", "Stream support");
constant trig_resub = special_trigger("!resub", "Someone announces a resubscription", "The subscriber", "tier, months, streak, multimonth, msg", "Stream support");
constant subgift = special_trigger("!subgift", "Someone gives a sub", "The giver", "tier, months, streak, recipient, multimonth, from_subbomb", "Stream support");
constant subbomb = special_trigger("!subbomb", "Someone gives random subgifts", "The giver", "tier, gifts", "Stream support");
constant trig_cheer = special_trigger("!cheer", "Any bits are cheered", "The cheerer", "bits, msg, msgid", "Stream support");
constant cheerbadge = special_trigger("!cheerbadge", "A viewer attains a new cheer badge", "The cheerer", "level", "Stream support");
constant charity = special_trigger("!charity", "Someone donates to a charity you're supporting", "The donor (if known)", ([
	"{platform}": "Where the donation happened eg twitch, tiltify",
	"{amount}": "Total amount given (with currency eg '3 USD')",
	"{msgid}": "Twitch message ID (if platform==twitch)",
	"{donorname}": "Donor name as provided in the donation - same as {username} if on Twitch",
]), "Stream support");
constant watchstreak = special_trigger("!watchstreak", "Someone achieved a new watch streak!", "The viewer", "months, reward", "Stream support");
constant timeout = special_trigger("!timeout", "A user got timed out or banned", "The victim", "", "Status");
constant channelreset = special_trigger("!channelreset", "The channel has fully gone offline. Corresponds to 'once per stream' settings.", "The broadcaster", ([]), "Status");
constant channelsetup = special_trigger("!channelsetup", "The channel has changed its category/title/CCLs", "The broadcaster", ([
	"{category}": "English name of the game or category being streamed in",
	"{title}": "Title of the stream",
	"{tags}": "Array of stream tags eg 'English', 'FamilyFriendly' - should be searched case insensitively",
	"{classifications}": "Array of content classification labels eg 'ProfanityVulgarity', 'ViolentGraphic'",
	"{tag_names}": "*(deprecated) Stream tags joined into a single string eg '[English], [FamilyFriendly]'",
	"{ccls}": "*(deprecated) Classifications joined into a string eg '[ProfanityVulgarity], [ViolentGraphic]'",
]), "Status");

class channel(mapping identity) {
	string name; //name begins with a hash and is all lowercase. Preference: Use this->login (no hash) instead.
	string color;
	int userid; string login, display_name;
	mapping raiders = ([]); //People who raided the channel this (or most recent) stream. Cleared on stream reset.
	//Command names are simple atoms (eg "foo" will handle the "!foo" command), or well-known
	//bang-prefixed special triggers (eg "!resub" for a channel's resubscription trigger).
	mapping(string:echoable_message) commands = ([]);
	//Map a reward ID to the redemption triggers for that reward. Empty arrays should be expunged.
	mapping(string:array(string)) redemption_commands = ([]);
	mapping botconfig, config;
	mapping(int:array) lastmsg = ([]); //The single most recent message from any particular user
	int(1bit) need_irc = 0; //Set to 1 if we definitely need an IRC connection
	array(string) xco_path() {return ({"irc", "id", userid});}

	protected void create(array commands) {
		botconfig = m_delete(identity, "data") || ([]);
		config = identity | botconfig;
		name = "#" + config->login; userid = config->userid;
		login = config->login; display_name = config->display_name;
		if (config->chatlog)
		{
			if (!channelcolor[name]) {if (++G->G->nextcolor>7) G->G->nextcolor=1; channelcolor[name]=G->G->nextcolor;}
			color = sprintf("\e[1;3%dm", channelcolor[name]);
		}
		else color = "\e[0m"; //Nothing will normally be logged, so don't allocate a color. If logging gets enabled, it'll take a reset to assign one.
		//Note that !demo has no userid and can't re-fetch login/display name.
		if (userid) {
			moderator_lookup();
			G->G->recent_user_sightings[userid] = login;
			if (!G->G->user_credentials_loaded) {werror("CREDENTIALS NOT LOADED, assume need IRC %O\n", display_name); need_irc = 1;} //Shouldn't happen - queries are serialized
			else if (!has_value(G->G->user_credentials[userid]->?scopes || ({ }), "channel:bot") && !G->G->bot_carries_sword[userid]) {
				//We may be able to use eventsub based on being a mod. Currently, this is
				//only checked for the bot's own user ID; in theory, we could use any user
				//for which we have user:read:chat and user:bot scopes that is also a
				//moderator of the channel, but this would require further changes inside
				//globals::establish_notifications() to change the selected user ID.
				//werror("No channel:bot permission and not mod for %O\n", display_name);
				need_irc = 1;
			}
			get_user_info(userid)->then() {
				if (config->login != __ARGS__[0]->login || config->display_name != __ARGS__[0]->display_name) {
					//Note: This is asynchronous, but we'll be triggering a reconnect shortly.
					werror("User details updated for %O - login %O->%O disp %O->%O\n",
						userid, config->login, __ARGS__[0]->login,
						config->display_name, __ARGS__[0]->display_name);
					G->G->DB->save_sql("update stillebot.botservice set login = :login, display_name = :display_name where twitchid = :id", __ARGS__[0])
						->then() {werror("Saved user details\n");}
						->thencatch() {werror("Unable to save user details:\n%s\n", describe_backtrace(__ARGS__[0]));};
				}
			};
		}
		load_commands(commands);
		establish_notifications(userid);
	}

	__async__ void moderator_lookup() {
		//If we have the necessary permissions, look up the full list of moderators,
		//and grant them immediate permission to use the web site.
		while (!G->G->user_credentials_loaded) sleep(0.125); //Shouldn't happen since we have serialized queries
		mapping creds = G->G->user_credentials[userid];
		if (!creds || !creds->scopes || !sizeof(creds->scopes & ({"moderation:read", "channel:manage:moderators"}))) return;
		array mods = await(get_helix_paginated("https://api.twitch.tv/helix/moderation/moderators",
			(["broadcaster_id": (string)userid]),
			(["Authorization": userid])));
		array prevmods = G->G->DB->load_cached_config(userid, "moderators")->mods || ({ });
		array nowmods = sort(mods->user_id); //Sort order doesn't matter as long as it's consistent. This will sort by user ID as strings, which is weird, but whatever.
		if (prevmods * " " != nowmods * " ")
			G->G->DB->save_config(userid, "moderators", (["lastcheck": time(), "mods": nowmods]));
	}

	void load_commands(array cmds) { //Could be inlined into create() if desired
		//Load up the channel's commands. Note that aliases are not stored in the database,
		//but are individually available here in the lookup mapping.
		commands = ([]);
		foreach (cmds, mapping cmd) {
			echoable_message response = commands[cmd->cmdname] = cmd->content;
			if (!mappingp(response)) continue; //No top-level flags, nothing to handle specially.
			if (response->aliases) {
				mapping duplicate = (response - (<"aliases">)) | (["alias_of": cmd->cmdname]);
				foreach (response->aliases / " ", string alias) {
					alias -= "!";
					if (alias != "") commands[alias] = duplicate;
				}
			}
			if (response->redemption) redemption_commands[response->redemption] += ({cmd->cmdname});
		}
	}

	void botconfig_save() {
		config = identity | botconfig; //Update the mapping synchronously - we'll also be notified via reconfigure shortly
		G->G->DB->save_config(userid, "botconfig", botconfig);
	}
	void reconfigure(mapping data) { //Called after a bot config change is noticed in the database
		config = identity | (botconfig = data);
	}

	//Drill down into any mapping. Could become global?? maybe??
	mapping _path(mapping base, string ... parts) {
		mapping ret = base;
		foreach (parts, string idx) {
			if (undefinedp(ret[idx])) ret[idx] = ([]);
			ret = ret[idx];
		}
		return ret;
	}

	void remove_bot_from_channel() {
		G->G->DB->save_sql("update stillebot.botservice set deactivated = now() where twitchid = :userid and deactivated is null", (["userid": userid]));
	}

	void stream_reset() {
		stream_reset_counter[userid]++;
		raiders = ([]);
		trigger_special("!channelreset", (["displayname": display_name, "name": login, "uid": (string)userid]), ([]));
		array|zero msgs = m_delete(stream_reset_messages, userid);
		if (msgs) foreach (msgs, array msg) _send_with_catch(@msg);
	}

	__async__ void delete_msg(string uid, string msgid) {
		await(G->G->DB->mutate_config(userid, "private") {m_delete(__ARGS__[0][uid] || ([]), msgid);});
		G->G->websocket_types->chan_messages->update_one(uid + "#" + userid, msgid);
	}

	__async__ void send_private_message(string login, echoable_message msg, string destcfg) {
		string uid = (string)await(get_user_id(login));
		mapping priv = await(G->G->DB->load_config(userid, "private"));
		mapping msgs = priv[uid]; if (!msgs) msgs = priv[uid] = ([]);
		mapping meta = msgs["_meta"]; if (!meta) meta = msgs["_meta"] = ([]);
		int id = ++meta->lastid;
		msgs[(string)id] = (["received": time(), "message": msg]);
		//NOTE: The destcfg has already been var-substituted, and then it gets reprocessed
		//when it gets sent. That's a bit awkward. Maybe the ideal would be to retain it
		//unprocessed, but keep the local vars, and then when it's sent, set _changevars?
		if (destcfg != "") {
			//TODO maybe: make destcfg accept non-string values, then it can just have
			//multiple parts.
			sscanf(destcfg, ":%d:%s", int timeout, string ack);
			msgs[(string)id]->acknowledgement = ack || destcfg;
			if (timeout) {
				msgs[(string)id]->expiry = time() + timeout;
				//NOTE: This isn't using xfr_call_out - the only cost of a bot hop is that the message
				//expiring won't get pushed out on the websocket. Private messages with timeouts will
				//usually expire very quickly (60s, maybe a few minutes at most), and if they last a
				//long time, the visual issue of leaving them there is not going to be relevant.
				//(Note that currently, if the bot crashes fully and this callout is lost, the message
				//will linger in the database, and be constantly skipped over for rendering - see
				//chan_messages::_get_message() - so it would be nice to clean them out eventually.)
				call_out(delete_msg, timeout, uid, (string)id);
			}
		}
		await(G->G->DB->save_config(userid, "private", priv));
		G->G->websocket_types->chan_messages->update_one(uid + "#" + userid, (string)id);
	}

	mapping(string:string) get_channel_variables(int|string|void uid) {
		mapping vars = G->G->DB->load_cached_config(userid, "variables");
		mapping ephemvars = G->G->variables[?(string)userid];
		if (ephemvars) {
			//Merge the base variables, and separately merge the per-user vars for each user.
			mapping peruser = vars["*"];
			mapping merged = vars | ephemvars;
			if (peruser && ephemvars["*"]) {
				//This is a lot of work. Maybe it'd be better to have a separate m["*?"] for the per-user ephemvars?
				mapping m = merged["*"] = ([]);
				foreach (peruser; string uid; mapping v)
					m[uid] = v | ([]);
				foreach (ephemvars["*"]; string uid; mapping v) {
					if (!m[uid]) m[uid] = ([]); //Unnecessary?
					m[uid] |= v;
				}
			}
			return merged;
		}
		return vars;
	}

	string set_variable(string var, string val, string action, mapping|void users)
	{
		//Per-user variable. If you try this without a user context, it will
		//use uid 0 aka "root" which doesn't exist in Twitch.
		int per_user = sscanf(var, "%s*%s", string user, var);
		int ephemeral = sscanf(var, "%s?", var);
		var = "$" + var + "?" * ephemeral + "$";
		mapping basevars = ephemeral ? G_G_("variables", (string)userid) : G->G->DB->load_cached_config(userid, "variables");
		//FIXME: What happens if user is (eg) "49497888" and not in the users[] mapping?
		mapping vars = per_user ? _path(basevars, "*", (string)users[?user]) : basevars;
		if (action == "add") {
			//Add to a variable, REXX-style (decimal digits in strings).
			//Anything unparseable is considered to be zero.
			val = (string)((int)vars[var] + (int)val);
		} else if (action == "spend") {
			//Inverse of add, but will fail (and return 0) if the variable
			//doesn't have enough value in it.
			int cur = (int)vars[var];
			if (cur < (int)val) return 0;
			val = (string)(cur - (int)val);
		}
		//Otherwise, keep the string exactly as-is.
		vars[var] = val;
		if (val == "" && per_user) {
			//Per-user variables don't need to store blank
			m_delete(vars, var);
			if (!sizeof(vars)) m_delete(basevars["*"], (string)users[?user]);
		}
		else if (val == "" && has_value(var, ':')) m_delete(vars, var); //Neither do grouped variables.
		if (ephemeral) return val; //Ephemeral variables are not pushed out to listeners.
		//Notify those that depend on this. Note that an unadorned per-user variable is
		//probably going to behave bizarrely in a monitor, so don't do that; use either
		//global variables or namespace to a particular user eg "$49497888*varname$".
		G->G->DB->save_config(userid, "variables", basevars);
		if (per_user) var = "$" + (string)users[?user] + "*" + var[1..];
		else if (!has_value(var, ':')) G->G->websocket_types->chan_variables->update_one(name, var - "$");
		//Note that we don't currently push out signals relating to grouped variables.
		//The only signal that would matter is "hey, there's a new grouped var", but
		//that's going to be fairly rare anyway. The update_one handler would need to
		//be enhanced to handle groups, and it's more complexity than it's worth. We
		//do, however, use variable_changed, so it's only the /c/variables page that
		//is missing out on this information (eg monitors work fine).
		event_notify("variable_changed", this, var, val);
		return val;
	}

	//For consistency, this is used for all vars substitutions. If, in the future,
	//we make $UNKNOWN$ into an error, or an empty string, or something, this would
	//be the place to do it.
	string|array _substitute_vars(string|array text, mapping vars, mapping person, mapping users) {
		if (arrayp(text)) return _substitute_vars(text[*], vars, person, users);
		//Replace shorthands with their long forms. They are exactly equivalent, but the
		//long form can be enhanced with filters and/or defaults.
		text = replace(text, (["%s": "{param}", "$participant$": "{participant}"]));
		if (!vars["{participant}"] && has_value(text, "{participant") && person->user) {
			//Note that {participant} with a delay will invite people to be active
			//before the timer runs out, but only if there's no {participant} prior
			//to the delay. And for the same reason, this doesn't allow multiple
			//filtered participant lists; having {participant|sub0} and {participant}
			//will give the same person for both (and they won't be a sub).
			sscanf(text, "%*s{participant%*1[|]%[^|}]%*[|]%[^|}]}", string filter, string dflt);
			array users = ({ });
			int limit = time() - 300; //Find people active within the last five minutes
			foreach (G_G_("participants", name[1..]); string name; mapping info)
				if (info->lastnotice >= limit && name != person->user) {
					if (filter == "" || has_value(info->badges || ({ }), filter)) users += ({name});
				}
			//If there are no other chat participants, pick the person speaking, even if they don't fit the filter.
			if (dflt == "") dflt = person->user;
			string chosen = sizeof(users) ? random(users) : dflt;
			vars["{participant}"] = chosen;
		}
		//TODO: Don't use the shortforms internally anywhere
		vars["{param}"] = vars["%s"]; vars["{username}"] = vars["$$"];
		vars["{dollar}"] = "$"; vars["$opbr$"] = "{"; vars["$clbr$"] = "}"; //Quick hacks in case it's fiddly
		//Scan for two types of substitution - variables and parameters
		return substitutions->replace(text) {
			sscanf(__ARGS__[0], "%[${]%[ ]%[^|$}]%[^$}]%[ ]%[$}]", string type, string prefix, string kwd, string filterdflt, string suffix, string tail);
			//TODO: Have the absence of a default be actually different from an empty one
			//So $var||$ would give an empty string if var doesn't exist, but $var$ might
			//throw an error or something. For now, they're equivalent, and $var$ will be
			//an empty string if the var isn't found.
			[string _, string filter, string dflt] = ((filterdflt + "||") / "|")[..2];
			string|array|zero value;
			array subscripts;
			if (has_value(kwd, '.')) [kwd, subscripts] = Array.shift(kwd / ".");
			if (type == "$" && sscanf(kwd, "%s*%s", string user, string basename) && basename) {
				//If the kwd is of the format "49497888*varname", and the type is "$",
				//look up a per-user variable called "*varname" for that user.
				user = users[user] || user;
				if (basename == "") value = user; //"$*$" or "$kwd*$" will give you the ID of that user.
				else if (mappingp(vars["*"])) value = vars["*"][user][?type + basename + tail];
			}
			else value = vars[type + kwd + tail];
			if (subscripts) foreach (subscripts, string sub) {
				if (arrayp(value)) {
					//Subscripting an array, whether with dot notation or (in the future)
					//some other notation allowing substitution within the subscript, is
					//one-based indexing. If the cast to integer fails, the result is
					//null (which will become the default, maybe blank), but if the string
					//is actually "0", we give back the length, REXX-style.
					int idx = (int)sub;
					if (sub == "0") value = (string)sizeof(value);
					else if (idx < 1 || idx > sizeof(value)) value = 0;
					else value = value[idx - 1];
				}
				else if (mappingp(value)) value = value[sub]; //Null if absent
				else value = 0; //If for any reason the subscripting fails, it will continue to be null.
			}
			if (!value || value == "") return dflt;
			if (arrayp(value)) value *= " "; //If you use an array in a string context, treat it as a set of words.
			if (function f = filter != "" && text_filters[filter]) value = f(value, dflt, this);
			return prefix + value + suffix;
		};
	}

	//Mutually recursive with _send_recursive. Call this rather than _send_recursive directly
	//when you want an error boundary that sends to cfg->error_handler, or if the call is being
	//delayed in some way.
	__async__ void _send_with_catch(mapping person, echoable_message message, mapping vars, mapping cfg) {
		if (mixed ex = catch {await(_send_recursive(person, message, vars, cfg));}) {
			//TODO: Carry context around, eg who triggered what command
			if (arrayp(ex) && sizeof(ex) && stringp(ex[0])) {
				if (cfg->error_handler) {
					vars["{error}"] = String.trim(ex[0]);
					await(_send_with_catch(person, cfg->error_handler->message, vars, cfg->error_handler->cfg));
				}
				if (cfg->simulate) cfg->simulate("ERROR: " + String.trim(ex[0]));
				else report_error("ERROR", String.trim(ex[0]), "");
				//werror("Backtrace:\n%s\n", describe_backtrace(ex[1]));
			}
			else werror("**** Error in command handling, unexpected format ****\n%s\n", describe_backtrace(ex));
		}
	}

	//Changes to vars[] will propagate linearly. Changes to cfg[] will propagate
	//within a subtree only. Change it only with |=.
	__async__ void _send_recursive(mapping person, echoable_message message, mapping vars, mapping cfg) {
		if (!message) return;
		if (!mappingp(message)) message = (["message": message]);
		//if (message->builtin == "participant") werror("_send_recursive %O\n", message);
		if (message->dest == "//") return; //Comments are ignored. Not even side effects.

		if (message->delay && message->delay != "") {
			int|string delay = message->delay;
			if (!intp(delay)) delay = (int)_substitute_vars((string)delay, vars, person, cfg->users);
			//Note that, if a string delay evaluates to zero - say, it has a bad variable
			//reference that falls to blank - this will call_out zero, which should work fine.
			//Note also that a delayed message does NOT block the promise; it is still a deferred
			//operation rather than a sleep inside the message-send operation.
			//And note that delayed messages do not hop to the other bot. This may need to change
			//in the future; if it does, all stream-reset handling will also need to hop correctly
			//(in case the bot hops during the half hour delay).
			if (delay < 0) {
				//A delay of -1 (shouldn't be other negative values) means "at stream reset".
				if (G->G->stream_online_since[userid])
					stream_reset_messages[userid] += ({({person, message | (["delay": 0, "_changevars": 1]), vars, cfg})});
				else {
					//TODO: What should happen if stream is currently offline? Right now, we
					//simply don't do the reset; would it be better to do the reset action
					//immediately? Should there be a dedicated node type that has a "message
					//now" and a "message later" (eg "/vip {param}" and "/unvip {param}") and
					//does NEITHER action if the stream is offline?
					//And if the stream has just gone offline (with a pending call_out for the
					//reset), should reset messages be permitted?
				}
			}
			else xfr_call_out(_send_with_catch, delay, person, message | (["delay": 0, "_changevars": 1]), vars, cfg);
			return;
		}
		if (message->_changevars)
		{
			//When a delayed message gets sent, override any channel variables
			//with their new values. There are some bizarre corner cases that
			//could result from this (eg if you delete a variable, it'll still
			//exist in the delayed version), but there's no right way to do it.
			vars = vars | get_channel_variables(person->uid);
			message->_changevars = 0; //It's okay to mutate this one, since it'll only ever be a bookkeeping mapping from delay handling.
		}

		if (message->dest == "/builtin") { //Deprecated way to call on a builtin
			//NOTE: Prior to 2021-05-16, variable substitution was done on the entire
			//target. It's now done only on the builtin_param (below).
			sscanf(message->target, "!%[^ ]%*[ ]%s", string cmd, string param);
			message = (message - (<"dest", "target">)) | (["builtin": cmd, "builtin_param": param]);
		}

		if (message->voice) cfg |= (["voice": message->voice]);
		//Legacy mode: dest is dest + " " + target, target doesn't exist
		if (has_value(message->dest || "", ' ') && !message->target) {
			sscanf(message->dest, "%s %s", string d, string t);
			cfg |= (["dest": d, "target": _substitute_vars(t, vars, person, cfg->users), "destcfg": message->action || ""]);
		}
		//Normal mode: Destination and target are separate fields
		//Note that message->action was a variables-only form of destcfg, so it is merged in too.
		else if (message->dest) cfg |= ([
			"dest": message->dest,
			"target": String.trim(_substitute_vars(message->target || "", vars, person, cfg->users)),
			"destcfg": _substitute_vars(message->action || message->destcfg || "", vars, person, cfg->users),
		]);

		//cfg->voice could be absent, blank, "0", or a voice ID eg "279141671"
		//Absent and blank mean "use the channel default" - config->defvoice - which
		//might be zero (meaning that the channel default is the global default).
		//"0" means "use the global default, even if it's not the channel default"
		//Otherwise, it's the ID of a Twitch user whose voice we should use. Note that
		//there's no check to ensure that we have permission to do so; if you add a
		//voice but don't grant permission to use chat, all chat messages will just
		//fail silently. (This would be fine if it's only used for slash commands.)
		//After all of these checks are passed, the final effective voice is stored
		//under cfg->speaker, which is the thing to query for any API calls where this
		//matters. Note that, if an action can ONLY be done by the broadcaster, it's
		//best to ignore cfg->speaker and use the broadcaster's ID regardless.
		string|zero voice = (cfg->voice && cfg->voice != "") ? cfg->voice : config->defvoice;
		if (!G->G->DB->load_cached_config(userid, "voices")[voice]) voice = 0; //Ensure that the voice hasn't been deauthenticated since the command was edited
		if (!voice) {
			//No voice has been selected (either explicitly or as the channel default).
			//Use the bot's global default voice, or the intrinsic voice (implicitly zero).
			voice = G->G->irc->id[0]->?config->?defvoice;
			//Even if this voice hasn't been activated for this channel, that's fine - it is
			//implicitly permitted for use by all channels.
		}
		if (voice != cfg->speaker) cfg |= (["speaker": voice]); //Record the effective voice that performs the actions

		if (message->builtin) {
			object handler = G->G->builtins[message->builtin] || message->builtin; //Chaining can be done by putting the object itself in the mapping
			if (objectp(handler)) {
				string|array param = _substitute_vars(message->builtin_param || "", vars, person, cfg->users);
				if (stringp(param)) param = ({param});
				mapping prov = await(spawn_task(handler->perform_builtin(this, person, param, cfg)));
				if (!prov) return; //No provisions? No output. (Note that empty provisions will still send the contained messages.)
				mapping cfg_changes = m_delete(prov, "cfg") || ([]);
				await(_send_with_catch(person, message->message, vars | prov, cfg | cfg_changes));
				return;
			}
			else message = (["message": sprintf("Bad builtin name %O", message->builtin)]); //Log error instead?
		}

		echoable_message msg = message->message;
		string|array expr(string input, int|void array_ok) { //Will only return an array if array_ok
			if (!input) return "";
			if (array_ok && arrayp(vars[input])) {
				if (message->casefold) return command_casefold(vars[input][*]);
				return vars[input];
			}
			string ret = _substitute_vars(input, vars, person, cfg->users);
			if (message->casefold) return command_casefold(ret); //Use the same case-folding algorithm as !command lookups use
			return ret;
		}
		switch (message->conditional) {
			case "string": //String comparison. If (after variable substitution) expr1 == expr2, continue.
			{
				if (expr(message->expr1) == expr(message->expr2)) break; //The condition passes!
				msg = message->otherwise;
				break;
			}
			case "contains": //String/array containment. Similar.
			{
				if (has_value(expr(message->expr2, 1), expr(message->expr1))) break; //The condition passes!
				msg = message->otherwise;
				break;
			}
			case "regexp":
			{
				if (!message->expr1) break; //A null regexp matches everything
				//Note that expr1 does not get variable substitution done. The
				//notation for variables would potentially conflict with the
				//regexp's own syntax.
				object re = simple_regex_cache[message->expr1];
				if (!re) re = simple_regex_cache[message->expr1] = Regexp.PCRE2(message->expr1);
				string matchtext = expr(message->expr2);
				int|array result = re->exec(matchtext);
				if (arrayp(result)) { //The regexp passes!
					//NOTE: Other {regexpNN} vars are not cleared. This may mean
					//that nested regexps can both contribute. I may change this
					//in the future, if I allow an easy way to set a local var.
					//NOTE: This is not compatible with array notation, much as I
					//would like to use that. {regexp0} is the entire matched text,
					//rather than the size of the array. Instead it may be better
					//to make an array {regexp} for the subparts (1-index), and
					//have a separate {match} for the entire text. Keep the numbered
					//strings around for backward compat; this may mean that it's
					//simply not worth adding the array.
					foreach (result / 2; int i; [int start, int end])
						vars["{regexp" + i + "}"] = matchtext[start..end-1];
					break;
				}
				//Otherwise, the return code is probably NOMATCH (-1). If it isn't, should we
				//show something to the user?
				msg = message->otherwise;
				break;
			}
			case "number": //Integer/float expression evaluator. Subst into expr, then evaluate. If nonzero, pass. If non-numeric, error out.
			{
				if (!G->G->evaluate_expr) msg = "ERROR: Expression evaluator unavailable";
				else if (mixed ex = catch {
					int|float|string value = G->G->evaluate_expr(expr(message->expr1), ({this, cfg}));
					if (value != 0 && value != 0.0 && value != "") break; //But I didn't fire an arrow...
					msg = message->otherwise;
				}) msg = "ERROR: " + (describe_error(ex)/"\n")[0];
				break;
			}
			case "spend":
			{
				string var = message->expr1;
				if (!var || var == "") break; //Blank/missing variable name? Not a functional condition.
				string val = set_variable(var, message->expr2, "spend", cfg->users);
				if (!val) msg = message->otherwise; //The condition DOESN'T pass if the spending failed.
				else if (!has_value(var, '*')) vars["$" + var + "$"] = val; //It usually WILL have an asterisk.
				break;
			}
			case "cooldown": //Timeout (defined in seconds, although the front end may show it as mm:ss or hh:mm:ss)
			{
				//HACK: When simulating, bypass cooldowns.
				if (cfg->simulate) {vars["{cooldown}"] = vars["{cooldown_hms}"] = "0"; break;}
				string key = message->cdname + name;
				if (has_prefix(key, "*")) key = vars["{uid}"] + key; //Cooldown of "*foo" will be a per-user cooldown.
				if (message->cdlength < 0) {
					//It's a till-end-of-stream cooldown. What we store is the stream-reset counter,
					//negated, and if the current one is different, the cooldown is considered to be
					//over. Note that this is a change from previous behaviour (pre 20260504).
					vars["{cooldown}"] = vars["{cooldown_hms}"] = "-1"; //Not relevant in this mode.
					int marker = -1 - stream_reset_counter[userid]; //Ensure that the marker is strictly negative
					if (!G->G->stream_online_since[userid])
						//Stream is not online, so all usage is blocked. Ideally, once the stream
						//goes online, usage will be permitted until the reset signal; currently,
						//when the stream goes offline, there's a half hour blocking period when
						//going online again won't reset cooldowns, but the command is still not
						//available, even to those not on cooldown.
						msg = message->otherwise;
					else if (marker != cooldown_timeout[key])
						//It's a new stream! (Or there's no timeout stored, which means it
						//hasn't been used this stream - zero won't equal any negative number.)
						cooldown_timeout[key] = marker;
					else
						//Same stream, cooldown is in effect.
						msg = message->otherwise;
					//Note that message->cdqueue is not supported here. It's now or never.
					break;
				}
				//Else it's a regular cooldown defined in seconds.
				int delay = cooldown_timeout[key] - time();
				if (delay < 0) { //The time has passed!
					cooldown_timeout[key] = time() + message->cdlength; //But reset it.
					vars["{cooldown}"] = vars["{cooldown_hms}"] = "0";
					break;
				}
				if (message->cdqueue) {
					//As well as bouncing to the Otherwise, we queue the original message
					//after the delay. (You probably don't often need an Otherwise here.)
					//Note that, as with regular delayed messages, a cooldown queue is a
					//deferral and NOT a pause. The promise won't be blocked on this.
					cooldown_timeout[key] = time() + delay + message->cdlength;
					xfr_call_out(_send_with_catch, delay, person, message | (["conditional": 0, "_changevars": 1]), vars, cfg);
				}
				//Yes, it's possible for the timeout to be 0 seconds.
				msg = message->otherwise;
				vars["{cooldown}"] = (string)delay;
				//Note that the hms format is defined by the span of the cooldown in total,
				//not the remaining time. A ten minute timeout, down to its last seconds,
				//will still show "00:15". If you want conditional rendering based on the
				//remaining time, use {cooldown} in a numeric condition.
				vars["{cooldown_hms}"] =
					(int)message->cdlength < 60 ? (string)delay :
					(int)message->cdlength < 3600 ? sprintf("%d:%02d", delay / 60, delay % 60) :
					sprintf("%d:%02d:%02d", delay / 3600, (delay / 60) % 60, delay % 60);
				break;
			}
			case "catch": { //Exception handling
				await(_send_with_catch(person, message | (["conditional": 0]), vars,
					cfg | (["error_handler": (["message": message->otherwise, "cfg": cfg])])));
				return;
			}
			default: break; //including UNDEFINED which means unconditional, and 0 which means "condition already processed"
		}
		if (!msg) return; //If a message doesn't have an Otherwise, it'll end up null.

		if (message->mode == "foreach") {
			//Originally, this only iterated over participants. To expand and generalize this,
			//create a builtin that gathers a collection of participants, and then foreach
			//will iterate over any collection. The builtin's args would specify the timeout
			//(or "no timeout" for all in chat), and would probably collect into something
			//akin to a variable. Then foreach mode would iterate over that variable.
			//NOTE: Due to Twitch API restrictions, the "everyone in chat" version of this
			//requires that the currently-selected voice be a moderator with scope permission
			//to read chatters (moderator:read:chatters). This is a tad awkward. Fortunately,
			//we can use the "active chatter" mode simply based on sightings in chat. This IS
			//going to create a bizarre disconnect; for example, you could say "everyone who
			//has been active within the last 15 minutes", and this may well include people
			//who are no longer listed in the "all chatters" list.
			//TODO: Allow the iteration to do other things than just select a user into "each"
			//Participant iteration is still a bit magical; ideally it should be transformed
			//as above, but without breaking backward compatibility.
			array users = ({ });
			if (string collname = message->collection) {
				mixed coll = vars[collname];
				if (arrayp(coll)) foreach (coll, string thing)
					await(_send_recursive(person, msg, vars | ([message->iterator: thing]), cfg));
				return;
			} else if (string varname = message->variable) {
				//Iterate over every user for whom there are variables.
				//Note that there may not be a specific variable; you'll need to do some
				//sort of check eg "$each*varname$" == "" to see if it's actually set.
				mapping vars = G->G->DB->load_cached_config(userid, "variables")["*"] || ([]);
				if (varname == "*") users = sort(indices(vars)); //Everyone who has any variable, in ID order.
				else {
					//Everyone who has this variable set, in descending order by the intification of
					//that variable. NOTE: If the variable is set to "0" or "foo", the person will be
					//included in the result, sorted at position 0; but if the variable is absent,
					//they will not be included at all. Thus this can be used - albeit without useful
					//sorting - for non-numeric variables too.
					array(int) values = ({ });
					varname = "$" + replace(varname, "$", "") + "$";
					foreach (vars; string uid; mapping v) if (v[varname]) {
						users += ({uid});
						values += ({-(int)v[varname]}); //Descending sort
					}
					sort(values, users);
				}
			} else if (message->participant_activity) {
				int limit = time() - (int)message->participant_activity; //eg find people active within the last five minutes
				foreach (G_G_("participants", name[1..]); string name; mapping info)
					if (info->lastnotice >= limit) users += ({info->userid});
			} else {
				//Ask Twitch who's currently in chat.
				//HACK: Since this is potentially expensive, we don't do this in simulation mode.
				if (cfg->simulate) return; //TODO: Maybe have it always use the broadcaster as the sole chatter?
				mapping tok = G->G->user_credentials[(int)voice];
				users = await(get_helix_paginated(
					"https://api.twitch.tv/helix/chat/chatters",
					(["broadcaster_id": (string)userid, "moderator_id": (string)voice]),
					(["Authorization": "Bearer " + tok->token]),
				));
			}
			cfg |= (["users": cfg->users | (["each": "0"])]);
			//Now that we've disconnected both cfg and cfg->users, it's okay to mutate.
			foreach (users, cfg->users->each) await(_send_recursive(person, msg, vars, cfg));
			return;
		}

		if (message->mode == "wrap") {
			//Process the message, collecting everything that would be emitted.
			//Combine those using the given joiner (default " "), prepend and/or
			//append fixed strings, and when the result exceeds 500 characters,
			//emit it. Note that wrapping will always delay messages until the
			//entire body has executed.
			//If wrap is nested inside wrap, the inner one shadows the outer until
			//the inner has completed.
			//TODO: Allow these aspects of wrap state to be configured somehow.
			//TODO: Allow wrapping to be by word or by piece. If by piece, collect
			//pieces until the next one would exceed 500, use the joiner only
			//between pieces in a single message, and emit prefix and suffix correctly.
			string prefix = message->prefix || "", suffix = message->suffix || "";
			mapping wrapstate = (["pieces": ({ }), "joiner": message->joiner || " "]);
			await(_send_recursive(person, msg, vars, cfg | (["wrapstate": wrapstate, "dest": ""])));
			//For now assuming wrap-by-word.
			string text = wrapstate->pieces * wrapstate->joiner;
			int len = 500 - sizeof(prefix) - sizeof(suffix);
			if (len < 80) {
				//It's unreasonable to have prefix and/or suffix so long that you get
				//less than a normal line of text in a single message. Since this is
				//not a normal situation, just wipe the prefix/suffix and wrap to 500.
				prefix = suffix = "";
				len = 500;
			}
			msg = ({ });
			while (sizeof(text) > len) {
				int pos = len;
				while (pos >= 0) if (text[pos] == ' ') break; else --pos;
				if (pos < 0) pos = len; //No word break position in time; hard break at length.
				msg += ({prefix + String.trim(text[..pos]) + suffix});
				text = String.trim(text[pos..]);
			}
			msg += ({prefix + text + suffix});
			//Continue on with the new message text. It will now be just text, though the
			//destination may affect the meaning of that.
		}

		if (mappingp(msg)) {await(_send_recursive(person, (["conditional": 0]) | msg, vars, cfg)); return;} //CJA 20230623: See other of this datemark.

		if (arrayp(msg))
		{
			if (message->mode == "random") {
				//Are there any options that are mappings with a "weight" attribute?
				//If so, do a weighted random.
				int totweight = 0;
				foreach (msg, echoable_message m)
					totweight += (mappingp(m) && m->weight) || 1;
				if (totweight == sizeof(msg)) msg = random(msg); //No weighting given, nice and easy.
				else {
					int selection = random(totweight);
					//If this turns out to be really expensive, precalculate the cumulative sums above
					foreach (msg, msg) { //This is sufficiently insane, I think.
						selection -= (mappingp(msg) && msg->weight) || 1;
						if (selection < 0) break;
					}
				}
			}
			else if (message->mode == "rotate") {
				string varname = message->rotatename;
				if (!varname || varname == "") varname = ".borked"; //Shouldn't happen, just guard against crashes
				int val = (int)vars["$" + varname + "$"];
				if (val >= sizeof(msg)) val = 0;
				msg = msg[val];
				vars["$" + varname + "$"] = set_variable(varname, (string)(val + 1), "", cfg->users);
			} else if (message->mode == "switch") {
				int opt = (int)expr(message->switchon);
				if (opt < 0 || opt > sizeof(msg)) //Should there be an "else" option?
					msg = "";
				else
					msg = msg[opt - 1]; //Humans prefer to count from 1.
			} else {
				//CJA 20230623: This previously kept all attributes from the current
				//message except for conditional, and merged that with the message.
				//Why? I don't understand what I was thinking at the time (see fbd850)
				//and it's causing issues with a random that contains groups. If it is
				//needed, it may be better to whitelist attributes to retain, rather
				//than blacklisting those to remove.
				foreach (msg, echoable_message m)
					await(_send_recursive(person, m, vars, cfg));
				return;
			}
			await(_send_recursive(person, (["conditional": 0, "message": msg]), vars, cfg)); //CJA 20230623: See other.
			return;
		}

		//And now we have just a single string to send.
		msg = _substitute_vars(msg, vars, person, cfg->users);
		string dest = cfg->dest || "", target = cfg->target || "", destcfg = cfg->destcfg || "";

		//Variable management. Note that these are silent, so commands may want to pair
		//these with public messages. (Silence is perfectly acceptable for triggers.)
		if (dest == "/set" && sscanf(target, "%[*?A-Za-z0-9:]", string var) && var && var != "")
		{
			string val = set_variable(var, msg, destcfg, cfg->users);
			//Variable names with asterisks are per-user (possibly this, possibly another),
			//and should not be stuffed back into the vars mapping.
			if (!has_value(var, '*')) vars["$" + var + "$"] = val;
			return;
		}

		if (echoable_message cmd = dest == "/chain" && commands[target]) {
			//You know what the chain of command is? It's a chain that I get, and then
			//I BREAK so that nobody else can ever be in command.
			if (cfg->chaindepth) return; //For now, no chaining if already chaining - hard and fast rule.
			//Note that cfg is largely independent in the chained-to command; the
			//only values retained are the chaindepth itself, and the "current user"
			//(normally the one who invoked it). Everything else - voice selection,
			//destination, etc - is reset to defaults as per the normal start of a
			//command. This does mean that a "User Vars" with no keyword will carry,
			//where one with a keyword won't. Unsure if this is good or bad.
			await(_send_recursive(person, cmd, vars | (["%s": destcfg]),
				(["users": (["": cfg->users[""]]), "chaindepth": cfg->chaindepth + 1])));
			return;
		}

		if (msg == "") return; //All other message destinations make no sense if there's no message.

		if (dest == "/web")
		{
			if (target == "") return; //Attempting to send to a borked destination just silences it
			if (cfg->simulate) cfg->simulate(sprintf("[Private to %s]: %s", target - "@", msg));
			else await(send_private_message(target - "@", msg, destcfg));
			return; //Nothing more to send here.
		}

		//It's a simple message; collect it for wrapping, don't send it.
		if (cfg->wrapstate) {cfg->wrapstate->pieces += ({msg}); return;}

		//Simulation of commands (for bulk testing etc) will capture all text sent, including
		//slash commands. TODO: Include the voice at the beginning of the message?
		if (cfg->simulate) {cfg->simulate(msg); return;}

		if (G->G->send_chat_command) {
			//Attempt to send the message(s) via the Twitch APIs if they have slash commands
			//Any that can't be sent that way will be sent the usual way.
			string|Concurrent.Future handled = G->G->send_chat_command(this, voice, msg, dest, target);
			if (objectp(handled) && handled->on_await) handled = await(handled);
			//Having a callback and slash commands may result in strange behaviour.
			//To absolutely guarantee that user-provided commands won't trigger slash commands,
			//prefix with "/chat ", which will force them to be sent via the API (not IRC).
			//NOTE: Some things here won't work with multiple messages, so there's no wordbreak
			//happening here. Reconsider this at some point; it would be nice if messages could
			//automatically get sent in multiple pieces instead of being dropped silently. Use
			//a wrap node if you wish to specify a prefix or suffix.
			if (cfg->callback && mappingp(handled) && arrayp(handled->data)) cfg->callback(vars, handled->data[0]);
			if (!stringp(handled)) return; //Promises have no meaningful response, and null means there's nothing to do
			msg = handled;
		}

		mapping tags = ([]);
		if (dest == "/w") msg = sprintf("%s %s %s", dest, target, msg); //Probably won't work.
		if (dest == "/reply") tags->reply_parent_msg_id = target;
		//NOTE: cfg->callback is not checked here; to reliably have the callback called, put
		//a /chat prefix on the message, ensuring that it will be sent via the API.
		if (voice == (string)G->G->bot_uid) voice = 0; //Use the intrinsic connection if possible.
		array msgs = wordbreak(msg);
		if (objectp(irc_connections[voice]) && !irc_connections[voice]->options->outdated) irc_connections[voice]->send(name, msgs[*], tags);
		else {
			if (!arrayp(irc_connections[voice])) spawn_task(voice_enable(voice, name, tags));
			irc_connections[voice] += msgs;
		}
	}

	//Send any sort of echoable message.
	//The vars will be augmented by channel variables, and can be changed in flight.
	//NOTE: To specify a default destination but allow it to be overridden, just wrap
	//the entire message up in another layer: (["message": message, "dest": "..."])
	//NOTE: Messages are a hybrid of a tree and a sequence. Attributes apply to the
	//tree (eg setting a dest applies it to that branch, and setting a delay will
	//defer sending of that entire subtree), but vars apply linearly, EXCEPT that
	//changes apply at time of sending. This creates a minor wart in the priority of
	//variables; normally, something in the third arg takes precedence over a channel
	//var of the same name, but if the message is delayed, the inverse is true. This
	//should never actually affect anything, though, as vars should contain things
	//like "%s", and channel variables are like "$foo$". (The "vars" here are better
	//termed "provisions" and will mostly be braced strings.)
	//NOTE: Variables should be able to be used in any user-editable text. This means
	//that all messages involving user-editable text need to come through send(), and
	//any that don't should be considered buggy.
	//If the ID of the message is needed, pass a callback (note that this is intended
	//for single-message sends, and if multiple messages are sent, it will only be
	//called once). Example: void cb(mapping vars, mapping params) --> params->id is
	//the message ID that just got sent.
	//CAUTION: Using a callback will prevent delayed messages from hopping to the other
	//bot. If a callback is used, keep any delays very short.
	Concurrent.Future send(mapping|zero person, echoable_message message, mapping|void vars, function|void callback) {
		//For convenience, system messages can be sent without an initiator - the broadcaster will do it.
		//(This is not the same thing as using the broadcaster's voice; it's as if the bcaster ran a command.)
		if (!person) person = (["user": login, "displayname": display_name, "uid": userid]);
		if (!is_active) Stdio.append_file("inactivebot.log", sprintf(#"==================\n%sInactive bot sending message:\nperson %O\nmessage %O\nvars %O\n%s\n",
			ctime(time()), person, message, vars, describe_backtrace(backtrace())));
		vars = get_channel_variables(person->uid) | (vars || ([]));
		vars["$$"] = person->displayname || person->user;
		vars["{uid}"] = (string)person->uid; //Will be "0" if no UID known
		return _send_with_catch(person, message, vars, (["callback": callback, "users": (["": (string)person->uid])]));
	}

	//Expand all channel variables, except for {participant} which usually won't
	//make sense anyway. If you want $$ or %s or any of those, provide them in the
	//second parameter; otherwise, just expand_variables("Foo is $foo$.") is enough.
	string expand_variables(string text, mapping|void vars, mapping|void users)
	{
		vars = get_channel_variables() | (vars || ([]));
		return _substitute_vars(text, vars, ([]), users || ([]));
	}

	void incoming_raid(mapping info) {
		raiders[(int)info->from_broadcaster_user_id] = time();
		mapping person = (["displayname": info->from_broadcaster_user_name,
			"name": info->from_broadcaster_user_login, "uid": info->from_broadcaster_user_id]);
		trigger_special("!raided", person, (["{viewers}": (string)info->viewers]));
	}

	int(1bit) is_mod(string uid) {
		if (uid == (string)userid) return 1; //Broadcaster counts as a mod
		if (!userid && uid == "3141592653589793") return 1; //Fake mod status for the fake mod
		return has_value(G->G->DB->load_cached_config(userid, "moderators")->mods || ({ }), uid);
	}
	void recheck_mod_status(string uid, int(1bit) now_mod) {
		mapping info = G->G->DB->load_cached_config(userid, "moderators");
		if (now_mod != is_mod(uid)) {
			array prevmods = info->mods || ({ });
			info->mods = now_mod ? prevmods + ({uid}) : prevmods - ({uid});
			sort(info->mods); //Order needs to be consistent with moderator_lookup()
			//Note that we do not update the timestamp here. If anything needs to know how recently
			//we checked mod status, it should see the oldest date relevant, and if we don't have
			//permission to list all mods, it will remain at zero.
			G->G->DB->save_config(userid, "moderators", info);
		}
	}

	multiset message_seen = (<>); //Not retained over code reload; duplicate handling should be very close in time.
	void chat_message_received(mapping data) {
		if (message_seen[data->message_id]) return;
		message_seen[data->message_id] = 1;
		mapping(string:mixed) person = data->person || gather_person_info_eventsub(data);
		if (person->uid && person->badges) recheck_mod_status((string)person->uid, (int)person->badges->_mod);
		request_rate_token(person->user, name);
		string msg = data->message->text;
		if (sscanf(msg, "\1ACTION %s\1", msg)) person->is_action_msg = 1;
		if (person->uid == userid && sscanf(msg, "fakecheer%d", int bits) && bits) {
			//Allow the broadcaster to "fakecheer100" (start of message only) to
			//test alerts etc. Note that "fakecheer-100" can also be done, if that
			//is ever useful to your testing. It may confuse things though!
			//Note that in shared chat, we only want to do this in the origin;
			//thus we check "is the chatter the channel?" rather than "does this
			//person have the broadcaster badge?".
			event_notify("cheer", this, person, bits, data, msg);
			trigger_special("!cheer", person, (["{bits}": (string)bits, "{msg}": msg, "{msgid}": data->message_id || ""]));
		}
		chatlog("[" + name + "] ", person, msg);
		if (person->user) {
			mapping p = G_G_("participants", name[1..], person->user);
			p->lastnotice = time();
			p->userid = person->uid;
			//Store a series of "mod0", "sub1", etc that can be checked with {participant|sub0}
			p->badges = ({
				"mod" + person->badges->?_mod,
				"sub" + person->badges->?_sub,
				"vip" + person->badges->?_vip,
			});
		}
		person->vars = ([
			"%s": msg, "{@mod}": person->badges->?_mod ? "1" : "0", "{@sub}": person->badges->?_sub ? "1" : "0",
			"{@vip}": person->badges->?vip ? "1" : "0",
			//Even without broadcaster permissions, it's possible to see the UUID of a reward.
			//You can't see the redemption ID, and definitely can't complete/reject it, but you
			//would be able to craft a trigger that responds to it.
			"{rewardid}": data->channel_points_custom_reward_id || "",
			"{msgid}": data->message_id || "",
			"{usernamecolor}": data->color || "", //Undocumented, mainly here as a toy
		]);
		event_notify("allmsgs", this, person, msg);
		trigger_special("!trigger", person, person->vars);
		//Check for a command, eg "!so streamername" or "!hello"
		sscanf(msg, "!%[^! ]%s", string cmdname, string param);
		echoable_message cmd = commands[command_casefold(cmdname || "")];
		if (!cmd) return; //Including if cmdname is blank or null
		switch (mappingp(cmd) && cmd->access) {
			case "vip": if (person->badges->?vip) break; //Else fall through; mods can execute VIP commands
			case "mod": if (person->badges->?_mod) break;
			case "none": return;
		}
		if (!param) param = "";
		//NOTE: Even though (as of 20260327) command_casefold is length-preserving, we can
		//use cmdname (which hasn't been case-folded) to do our measurements. First, parse
		//the entire message and find all emotes in it; then strip off as many characters
		//as the cmdname has, plus one for the bang; and then clean up spaces. This assumes
		//that the command name does not contain any emotes (which currently won't happen;
		//Twitch won't send emote IDs for text beginning with a bang), and that emotes do
		//not contain spaces, which would be weird.
		string emoted = "";
		if (data->message->fragments) foreach (data->message->fragments, mapping f) { //EventSub-style emotes
			if (f->type == "emote") emoted += sprintf("\uFFFAe%s:%s\uFFFB", f->emote->id, f->text);
			else if (f->type == "cheermote") emoted += sprintf("\uFFFAe/%s/%s:%s\uFFFB", f->cheermote->prefix, f->cheermote->bits, f->text);
			else if (f->text) emoted += f->text;
		} else if (person->emotes) { //IRC-style emotes
			string residue = msg; int offset = 0;
			foreach (person->emotes, [string id, int start, int end]) {
				emoted += sprintf("%s\uFFFAe%s:%s\uFFFB",
					residue[..start - offset - 1], //Text before the emote
					id, residue[start-offset..end-offset], //Emote ID and name
				);
				residue = residue[end - offset + 1..];
				offset = end + 1;
			}
			emoted += residue;
		}
		person->vars["%s"] = String.trim(param);
		person->vars["{@emoted}"] = String.trim(emoted[sizeof(cmdname)+1..]);
		send(person, cmd, person->vars);
	}

	//Designed around the EventSub chat notification but can also handle IRC notifs
	void chat_notification_received(mapping notif) {
		if (notif->message_id) {
			if (!stringp(notif->message_id)) werror("NON STRING MESSAGE ID IN NOTIF: %O\n", notif); //Shouldn't happen, probably a bug somewhere
			if (message_seen[notif->message_id]) return;
			message_seen[notif->message_id] = 1;
		}
		mapping(string:mixed) person = gather_person_info_eventsub(notif);
		switch (notif->notice_type) {
			case "unraid": break; //Raid has been cancelled - might be worth notifying raidfinder if it caused the raid in the first place
			case "sub":
				Stdio.append_file("subs.log", sprintf("\n%sDEBUG SUB: chan %s raw %O\n", ctime(time()), name, notif));
				trigger_special("!sub", person, ([
					"{tier}": notif->sub->sub_tier[0..0],
					"{multimonth}": (string)(notif->sub->duration_months || 1),
				]));
				event_notify("subscription", this, "sub", person, notif->sub->sub_tier[0..0], 1, notif, "");
				break;
			case "resub":
				Stdio.append_file("subs.log", sprintf("\n%sDEBUG RESUB: chan %s raw %O\n", ctime(time()), name, notif));
				trigger_special("!resub", person, ([
					"{tier}": notif->resub->sub_tier[0..0],
					"{months}": (string)(notif->resub->cumulative_months || "0"),
					"{streak}": (string)(notif->resub->streak_months || "0"),
					"{multimonth}": (string)(notif->resub->duration_months || "1"),
					"{msg}": notif->message->text, "{msgid}": notif->message_id || "",
				]));
				event_notify("subscription", this, "resub", person, notif->resub->sub_tier[0..0], 1, notif, notif->message->text);
				break;
			case "sub_gift":
				Stdio.append_file("subs.log", sprintf("\n%sDEBUG SUBGIFT: chan %s raw %O\n", ctime(time()), name, notif));
				//Note: Sub bombs get announced first, followed by their individual gifts.
				//It may be that the community_gift_id is guaranteed unique, but in case
				//it can't, we count down the messages as we see them.
				if (subbomb_ids[notif->sub_gift->community_gift_id] > 0) {
					subbomb_ids[notif->sub_gift->community_gift_id]--;
					notif->came_from_subbomb = "1"; //Hack in an extra parameter
				}
				trigger_special("!subgift", person, ([
					"{tier}": notif->sub_gift->sub_tier[0..0],
					"{months}": "1", "{streak}": "1", //Not available any more??
					"{recipient}": notif->sub_gift->recipient_user_name,
					"{multimonth}": (string)(notif->sub_gift->duration_months || 1),
					"{from_subbomb}": notif->came_from_subbomb || "0",
				]));
				event_notify("subscription", this, "subgift", person, notif->sub_gift->sub_tier[0..0], 1, notif, "");
				break;
			case "community_sub_gift":
				Stdio.append_file("subs.log", sprintf("\n%sDEBUG SUBBOMB: chan %s raw %O\n", ctime(time()), name, notif));
				subbomb_ids[notif->community_sub_gift->id] += (int)notif->community_sub_gift->total;
				trigger_special("!subbomb", person, ([
					"{tier}": notif->community_sub_gift->sub_tier[0..0],
					"{gifts}": (string)notif->community_sub_gift->total,
					"{multimonth}": "1", //Not applicable to sub bombs
				]));
				event_notify("subscription", this, "subbomb", person, notif->community_sub_gift->sub_tier[0..0], notif->community_sub_gift->total, notif, "");
				break;
			case "watch_streak": trigger_special("!watchstreak", person, ([
				"{months}": (string)notif->watch_streak->streak_count,
				"{reward}": (string)notif->watch_streak->channel_points_awarded,
			]));
			break;
			case "bits_badge_tier": trigger_special("!cheerbadge", person, ([
				"{level}": (string)notif->bits_badge_tier->tier,
			])); break;
			case "announcement": chatlog(sprintf("** %s ** ", name), person, notif->message->text); break; //The /announce command
			case "charity_donation": {
				//What would be the most useful info to give to the special trigger?
				//We have the amount in cents (or equivalent), the number of decimal places to use
				//(eg 2 for dollars), and the currency code.
				mapping amt = notif->charity_donation->amount;
				string value = (string)amt->value;
				trigger_special("!charity", person, ([
					"{platform}": "twitch",
					"{amount}": value[..<amt->decimal_place] + "." + value[<amt->decimal_place+1..] + " " + amt->currency,
					"{msgid}": notif->message_id || "", //Does this happen? Is there a message at all?
					"{donorname}": person->displayname,
				]));
				break;
			}
		}
	}

	//Happy Eyeballs-inspired algorithm for handling the IRC and EventSub messaging.
	//When something arrives on EventSub, it is immediately delivered to the functions above,
	//which will record the message ID as having been seen. When one arrives on IRC, if it
	//has already been seen, no need to do anything; but if it has not been seen, wait a bit,
	//then process it, giving EventSub a chance to come in just behind it. This will mean that
	//channels still using IRC will experience a small amount of additional lag, but most of
	//the time, processing will happen via EventSub, and IRC exists as a backup.
	mapping subbomb_ids = ([]);
	void irc_message(string type, string chan, string msg, mapping params) {
		if (message_seen[params->id]) return;
		call_out(irc_message_delayed, 0.125, type, chan, msg, params);
	}
	void irc_message_delayed(string type, string chan, string msg, mapping params) {
		if (message_seen[params->id]) return;
		mapping(string:mixed) person = gather_person_info_irc(params, msg);
		if (person->uid && person->badges) recheck_mod_status((string)person->uid, (int)person->badges->_mod);
		lastmsg[(int)person->uid] = ({msg, params});
		if (!is_active) return;
		mapping event = ([ //Applicable only to NOTICE/USERNOTICE messages
			"_raw": params,
			"notice_type": params->msg_id, "message_id": params->id,
			"broadcaster_user_id": userid,
			"broadcaster_user_login": login,
			"broadcaster_user_name": display_name,
			"chatter_is_anonymous": 0, //FIXME: How do anonymous sub gifts etc get reported in IRC?
			"chatter_user_id": (string)person->uid,
			"chatter_user_login": person->user,
			"chatter_user_name": person->displayname,
			"color": params->color,
			//"badges": FIXME,
			"system_message": params->system_msg,
			"message": ([
				"text": msg,
				"fragments": ({(["type": "text", "text": msg])}), //NOTE: IRC-provided notices will not include emote details
			]),
		]);
		//For some unknown reason, certain types of notification come through
		//as PRIVMSG when they would more logically be a NOTICE. They're usually
		//suppressed from the default chat view, but are visible to bots.
		if (params->user == "jtv" && type == "PRIVMSG") type = "NOTICE";
		switch (type) {
			//For notices, reformat as needed, then hand it to the EventSub notice handler.
			case "NOTICE": case "USERNOTICE": switch (params->msg_id) { //CAUTION: This is the notification type, not to be confused with the message_id which is params->id.
				case "sub": event->sub = ([
					"sub_tier": subtier_irc_to_eventsub(params->msg_param_sub_plan),
					"is_prime": params->msg_param_sub_plan == "Prime",
					"duration_months": (int)params->msg_param_multimonth_duration,
				]); break;
				case "resub": event->resub = ([
					"sub_tier": subtier_irc_to_eventsub(params->msg_param_sub_plan),
					"is_prime": params->msg_param_sub_plan == "Prime",
					"cumulative_months": (int)params->msg_param_cumulative_months,
					"duration_months": (int)params->msg_param_multimonth_duration,
					"streak_months": (int)params->msg_param_streak_months,
					"is_gift": params->msg_param_was_gifted == "true",
					"gifter_is_anonymous": 0, //FIXME: How are anonymously-given gift resubs reported? For now, they will be buggy if sighted on IRC.
					"gifter_user_id": params->msg_param_gifter_id,
					"gifter_user_login": params->msg_param_gifter_login,
					"gifter_user_name": params->msg_param_gifter_name,
				]); break;
				case "subgift": event->notice_type = "sub_gift"; event->sub_gift = ([
					"duration_months": (int)params->msg_param_multimonth_duration,
					"cumulative_total": (int)params->msg_param_sender_count,
					"recipient_user_id": params->msg_param_recipient_id,
					"recipient_user_login": params->msg_param_recipient_login,
					"recipient_user_name": params->msg_param_recipient_name,
					"sub_tier": params->msg_param_sub_plan,
					"community_gift_id": params->msg_param_origin_id,
				]); break;
				case "submysterygift": event->notice_type = "community_sub_gift"; event->community_sub_gift = ([
					"id": params->msg_param_origin_id,
					"total": (int)params->msg_param_mass_gift_count,
					"sub_tier": params->msg_param_sub_plan,
					"cumulative_total": (int)params->msg_param_sender_count,
				]); break;
				//To my knowledge, the only viewermilestone that ever got implemented is watch-streak
				case "viewermilestone": switch (params->msg_param_category) {
					case "watch-streak": //"X sparked a watch streak!" params->msg_param_category == "watch-streak", also has a msg_param_value == months
						event->notice_type = "watch_streak";
						event->watch_streak = ([
							"channel_points_awarded": (int)params->msg_param_copoReward,
							"streak_count": (int)params->msg_param_value,
						]);
						break;
					default: break;
				}
				break;
				case "bitsbadgetier": event->notice_type = "bits_badge_tier"; event->bits_badge_tier = ([
					"tier": (int)params->msg_param_threshold,
				]); break;
				case "charitydonation": event->notice_type = "charity_donation"; event->charity_donation = ([
					"amount": ([
						//HACK: Assume dollars here
						"value": (int)(params->msg_param_donation_amount - "."),
						"decimal_place": 2,
						"currency": params->msg_param_donation_currency,
					]),
				]); break;
			}
			chat_notification_received(event);
			break;
			case "WHISPER": break; //Not currently supported; will need to figure out proper authentication.
			case "PRIVMSG": chat_message_received(([
				"message_id": params->id,
				"person": person, //HACK - For IRC-generated messages, we pass the person mapping in, for simplicity
				"message": (["text": msg]),
				"color": params->color,
				"channel_points_custom_reward_id": params->custom_reward_id,
			])); break;
			case "CLEARMSG": case "CLEARCHAT": break; //Handled via EventSub instead. There's no message ID so we can't dedup like the others.
			case "USERSTATE": break;
			default: werror("Unknown message type %O on channel %s\n", type, name);
		}
	}

	//The delete-msg hook has target (the user who got purged), and msgid.
	//The very similar delete-msgs hook has person (ditto) and target, which may be null.
	//(If target is null, all chat got cleared ("/clear").)
	//NOTE: The target in deletemsg is the login, but in deletemsgs it's the userid.
	//When anyone's chat gets deleted, that user gets removed from the participant list,
	//so autobanned people won't ever get acknowledged accidentally.
	void delete_single_message(string login, string msgid) {
		event_notify("deletemsg", this, login, msgid);
		G_G_("participants", name[1..], login)->lastnotice = 0;
	}

	//NOTE: The duration is not available on EventSub. We'd need to subscribe to channel.moderate which
	//requires a bunch more permissions; currently we don't have those perms, and the only loss is the
	//timeout duration.
	__async__ void delete_user_messages(string|int target) {
		G_G_("banned_list", (string)userid)->stale = 1; //When anyone's banned/timed out, drop the banned users cache
		event_notify("deletemsgs", this, target);
		mapping user = await(get_user_info(target));
		if (array m = lastmsg[(int)target]) {
			//Log the last message of timed-out/banned users for reference.
			//Might help with updating autoban.
			Stdio.append_file("timeouts.log", sprintf("====== %sTimed out: %O\nLast message: %O\n", ctime(time()), target, m));
		}
		G_G_("participants", name[1..], user->login)->lastnotice = 0;
		trigger_special("!timeout", ([
			"nick": user->login, "user": user->login,
			"uid": (int)user->id,
			"displayname": user->display_name,
		]), ([]));
	}

	void delete_all_messages() {
		event_notify("deletemsgs", this, 0); //All chat has been cleared
	}

	void chatlog(string pfx, mapping person, string msg) {
		if (!config->chatlog) return;
		int wid = (Stdio.stdin->tcgetattr()->?columns || 1024) - sizeof(pfx);
		msg = person->displayname + (person->is_action_msg ? " " : ": ") + msg;
		if (person->badges->?_mod) msg = "\u2694 " + msg;
		msg = string_to_utf8(msg) + " "; //Trailing space improves wrapping with %= mode
		write("%s%s\e[0m", color, sprintf("%*s%-=*s\n",sizeof(pfx),pfx,wid,msg));
	}

	void trigger_special(string special, mapping person, mapping prov) {
		if (!is_active) return;
		echoable_message response = commands[special];
		if (!response) return;
		//if (has_value(prov, 0)) werror("DEBUG: Special %O got provisions %O\n", special, prov); //Track down those missing-info errors
		send(person, response, prov);
	}

	int _cached_error_count, _cached_error_count_time; //Cache gets discarded on code reload, no big deal
	__async__ void report_error(string level, string message, string|void context) {
		//NOTE: This can currently be called on a non-active bot. Normally there should
		//be no way to trigger errors that aren't already restricted to active bots, but
		//if there is something, we need to see the error reported.
		string msgid;
		await(G->G->DB->mutate_config(userid, "errors") {
			__ARGS__[0]->msglog += ({([
				"id": msgid = (string)++__ARGS__[0]->nextid,
				"datetime": time(0),
				"level": level,
				"message": message,
				"context": context || "",
			])});
			++_cached_error_count; //Cache staleness is not affected here - we just assume an increment.
		});
		G->G->websocket_types->chan_errors->update_one("#" + userid, msgid);
	}

	//Count the number of error/warning messages still pending.
	//If cacheable is 1 and we have a recent figure, it'll use that (might not be entirely accurate).
	__async__ int error_count(int(1bit) cacheable) {
		if (cacheable && _cached_error_count_time > time() - 600) return _cached_error_count;
		mapping err = await(G->G->DB->load_config(userid, "errors"));
		_cached_error_count_time = time();
		if (err->msglog && sizeof(err->msglog)) {
			array msglog = err->msglog;
			if (err->lastread) {
				if ((int)err->lastread >= (int)msglog[-1]->id) return _cached_error_count = 0; //Common case: All messages read.
				//In theory this could binary search for the right ID, but in practice,
				//not worth the hassle. The most common case will be that all messages
				//have been read, or none have, both of which will be quick.
				foreach (msglog; int i; mapping msg) {
					if ((int)msg->id > (int)err->lastread) {
						msglog = msglog[i..];
						break;
					}
				}
			}
			multiset vis = err->visibility ? (multiset)err->visibility : (<"ERROR", "WARN">);
			return _cached_error_count = `+(@vis[err->msglog->level[*]]);
		}
		return _cached_error_count = 0;
	}

	protected string _sprintf(int type) {return type == 'O' && sprintf("channel(%O)", login);}
}

void irc_message(string type, string chan, string msg, mapping attrs) {
	object channel = G->G->irc->channels[chan];
	if (channel) channel->irc_message(type, chan, msg, attrs);
}

void irc_closed(mapping options) {
	::irc_closed(options);
	if (options->voiceid) m_delete(irc_connections, options->voiceid);
}

@export: object connect_to_channel(string|int user) {
	return get_user_info(user, intp(user) ? "id" : "login")->then() {
		G->G->DB->save_sql(#"insert into stillebot.botservice values (:id, null, :login, :display_name)
			on conflict (twitchid) do update set deactivated = null", __ARGS__[0]);
	};
}

@hook_stream_reset: int stream_reset(object channel) {channel->stream_reset();}

@EventNotify("channel.channel_points_automatic_reward_redemption.add=1",
	({"channel:read:redemptions", "channel:manage:redemptions"})):
void autoreward(object channel, mapping data) {
	//Some automatic rewards (eg "unlock emote") cost channel points. Others (eg "gigantify")
	//cost bits. The ones that cost bits count as cheers and advance goal bars by also triggering
	//the channel.bits.use event, so currently none of these actually need to do anything.
	//werror("AUTO REWARD %O %O\n", channel, data);
}

//NOTE: The docs say only that moderation:read can enable this. What if you have manage
//but not read? This is fine for querying the list of mods, but not for these messages. Odd.
@EventNotify("channel.moderator.add=1", ({"moderation:read"})):
void addmod(object channel, mapping data) {channel->recheck_mod_status(data->user_id, 1);}
@EventNotify("channel.moderator.remove=1", ({"moderation:read"})):
void remmod(object channel, mapping data) {channel->recheck_mod_status(data->user_id, 0);}

@EventNotify("channel.chat.message=1", ({"channel:bot"}), "user_id"):
void chatmessage(object channel, mapping data) {channel->chat_message_received(data);}
@EventNotify("channel.chat.notification=1", ({"channel:bot"}), "user_id"):
void chatnotification(object channel, mapping data) {channel->chat_notification_received(data);}
@EventNotify("channel.chat.clear=1", ({"channel:bot"}), "user_id"):
void delete_all_messages(object channel, mapping data) {channel->delete_all_messages();}
@EventNotify("channel.chat.clear_user_messages=1", ({"channel:bot"}), "user_id"):
void clear_user_messages(object channel, mapping data) {channel->delete_user_messages(data->target_user_id);}
@EventNotify("channel.chat.message_delete=1", ({"channel:bot"}), "user_id"):
void delete_single_message(object channel, mapping data) {channel->delete_single_message(data->target_user_login, data->message_id);}

@EventNotify("channel.update=2"): __async__ void channel_setup_changed(object channel, mapping info) {
	//As of 20240401, this notification does not include stream tags. Even worse, there's a
	//short time delay during which the OLD tags are returned by the API. So we lag out by
	//a bit, *then* query the tags. Can eliminate both if the notification grows tags.
	if (!channel) return;
	sleep(0.5);
	mapping chaninfo = await(get_channel_info(info->broadcaster_user_name));
	channel->trigger_special("!channelsetup", ([
		//Synthesize a basic person mapping
		"user": info->broadcaster_user_login,
		"displayname": info->broadcaster_user_name,
		"uid": info->broadcaster_user_id,
	]), ([
		"{category}": info->category_name,
		"{title}": info->title,
		"{tag_names}": sprintf("[%s]", chaninfo->tags[*]) * ", ",
		"{ccls}": sprintf("[%s]", info->content_classification_labels[*]) * ", ",
		"{tags}": chaninfo->tags,
		"{classifications}": info->content_classification_labels,
	]));
}

void session_cleanup() {
	//Go through all HTTP sessions and dispose of old ones
	//Done on both bots. Note that aged-out sessions continue to be used until one of these
	//periodic checks, meaning that they last for 7 days plus a random interval. If that is
	//deemed a problem, change load_session() to check for expiration.
	G->G->http_session_cleanup = call_out(session_cleanup, 86400);
	G->G->DB->query_rw("delete from stillebot.http_sessions where active < now () - '7 days'::interval");
}

__async__ void http_handler(Protocols.HTTP.Server.Request req) {
	#ifdef STILLEBOT_HTTP_TIMINGS
	//werror("STILLEBOT_HTTP_TIMINGS [fd %d] Start\n", req->my_fd->query_fd());
	sleep(1); //Delay queries (but count the time without this)
	req->misc->timings = System.Timer();
	#endif
	G->G->serverstatus_statistics->http_request_count++;
	req->misc->session = await(G->G->DB->load_session(req->cookies->session));
	if (string dest = req->request_type == "GET" && req->misc->session->autoxfr) {
		//This check shouldn't be necessary; the session value can't easily be set except on this one host.
		string host = deduce_host(req->request_headers);
		if (host == "sikorsky.rosuav.com") {
			mapping resp = redirect("https://" + dest + req->full_query, 301);
			resp->extra_heads["Set-Cookie"] = "session=" + req->misc->session->cookie + "; Path=/; Max-Age=604800; SameSite=Lax; HttpOnly"
				+ (has_suffix(host, "mustardmine.com") ? "; Domain=mustardmine.com" : "");
			req->response_and_finish(resp);
			return;
		}
		//Otherwise carry on as if the autoxfr marker wasn't there. (This also applies to non-GET requests.)
	}
	//TODO maybe: Refresh the login token. Currently the tokens don't seem to expire,
	//but if they do, we can get the refresh token via authcookie (if present).
	[function handler, array args] = find_http_handler(req->not_query);
	//If we receive URL-encoded form data, assume it's UTF-8.
	if (req->request_headers["content-type"] == "application/x-www-form-urlencoded" && mappingp(req->variables))
	{
		//NOTE: We currently don't UTF-8-decode the keys; they should usually all be ASCII anyway.
		foreach (req->variables; string key; mixed value) catch {
			if (stringp(value)) req->variables[key] = utf8_to_string(value);
		};
	}
	mapping|string resp;
	if (mixed ex = handler && catch {
		mixed h = handler(req, @args); //Either a promise or a result (mapping/string).
		resp = objectp(h) && h->on_await ? await(h) : h; //Await if promise, otherwise we already have it.
	}) {
		werror("HTTP handler crash: %O\n", req->full_query);
		werror(describe_backtrace(ex));
		resp = (["error": 500, "data": "Internal server error\n", "type": "text/plain; charset=\"UTF-8\""]);
	}
	if (!resp)
	{
		//werror("HTTP request: %s %O %O\n", req->request_type, req->not_query, req->variables);
		//werror("Headers: %O\n", req->request_headers);
		resp = ([
			"data": "No such page.\n",
			"type": "text/plain; charset=\"UTF-8\"",
			"error": 404,
		]);
	}
	if (stringp(resp)) resp = (["data": resp, "type": "text/plain; charset=\"UTF-8\""]);
	//All requests should get to this point with a response.

	if (!resp->extra_heads) resp->extra_heads = ([]);
	//As of 20190122, the Pike HTTP server doesn't seem to handle keep-alive.
	//The simplest fix is to just add "Connection: close" to all responses.
	//CJA 20251211: Seems this isn't an issue any more? Trying keep-alive again.
	//resp->extra_heads->Connection = "close";
	resp->extra_heads["Access-Control-Allow-Origin"] = "*";
	resp->extra_heads["Access-Control-Allow-Private-Network"] = "true";
	mapping sess = req->misc->session;
	if (sizeof(sess) && !sess->fake) {
		//Note that we _could_ await and capture unconditionally, but if we already have a cookie
		//(the common case), there's no need to delay HTTP response until the database returns.
		//NOTE: There's still the potential for a race between two HTTP requests; if you start
		//both, one of them makes a change, then end both, the second one to end will win. It may
		//be worth having an explicit "save session" action (rather than simply mutating the
		//mapping and returning), which won't solve all problems, but it will at least mean that
		//the one that made the change will definitely apply it. If two pages simultaneously make
		//changes, there's not much to do about it.
		if (!sess->cookie) sess->cookie = await(G->G->DB->save_session(sess));
		else G->G->DB->save_session(sess);
		string host = deduce_host(req->request_headers);
		if (sess->cookie) resp->extra_heads["Set-Cookie"] = "session=" + sess->cookie + "; Path=/; Max-Age=604800; SameSite=Lax; HttpOnly"
			+ (has_suffix(host, "mustardmine.com") ? "; Domain=mustardmine.com" : "");
	}
	//Indicate to servers which URL is the canonical one. TODO: Should the ?mtime cachebusters be
	//removed from the canonical URL? With JS files, they may potentially include chained lookups
	//with corresponding chained cachebusters, so does this affect canonicalization?
	resp->extra_heads->Link = sprintf("<%s%s>; rel=\"canonical\"", G->G->instance_config->http_address, req->full_query);
	#ifdef STILLEBOT_HTTP_TIMINGS
	werror("STILLEBOT_HTTP_TIMINGS [fd %d] Done %O\n", req->my_fd->query_fd(), req->misc->timings->get());
	#endif
	req->response_and_finish(resp);
	//For some reason, open files are accumulating, sometimes reaching critical levels,
	//without triggering garbage collection. This MAY be related to HTTP requests, but
	//even if it's not, this is a place that gets hit fairly often, so we'll do the
	//collection here.
	//CJA 20251211: Solving keep-alive issues reduces the rate at which they accumulate
	//but does not deal with the problem. Must be a floop somewhere. So let's keep the
	//forced garbage collection for now.
	gc();
	#ifdef STILLEBOT_HTTP_TIMINGS
	werror("STILLEBOT_HTTP_TIMINGS [fd %d] GC complete %O\n", req->my_fd->query_fd(), req->misc->timings->get());
	#endif
}

void ws_msg(Protocols.WebSocket.Frame frm, mapping conn)
{
	if (function f = bounce(this_function)) {f(frm, conn); return;}
	//Depending on timings, we might not have loaded the session yet. Hold all messages till we have.
	if (arrayp(conn->session)) {conn->session += ({frm}); return;}
	//Check for an expired session. It's highly unlikely that a websocket will be idle for a week
	//without anything pinging the session, but much more likely that the user logs out in another
	//tab, which should kick the websocket's session and login.
	//Note that this is the only place we reload the session. Changes to an existing session are not
	//currently picked up. That means, if you log in again (eg to add scopes), the token will most
	//likely be broken. This may require redefining "http_sessions_deleted" to "session_login_changed"
	//or something, and using it for both. Reconsider this if tokens get removed from session though.
	if (conn->session->user && !conn->session->fake && G->G->http_sessions_deleted[conn->session->cookie]) {
		//This is only relevant if the user's logged in; otherwise, I don't think anyone will
		//much care if a still-connected socket remains. We then keep a list of removed sessions.
		string cookie = conn->session->cookie;
		conn->session = ({frm});
		G->G->DB->load_session(cookie)->then() { //TODO: Deduplicate, again
			if (sizeof(__ARGS__[0]) < 2) {
				//No active session. Kick the socket.
				conn->sock->send_text(Standards.JSON.encode(([
					"cmd": "*DC*",
					"error": "Logged out.",
				])));
				return;
			}
			//Otherwise, we have a session, so go ahead and use it (freshly loaded).
			//And we can drop it from the deleted list, so we don't keep checking.
			array pending = conn->session;
			conn->session = __ARGS__[0];
			m_delete(G->G->http_sessions_deleted, conn->session->cookie);
			ws_msg(pending[*], conn);
		};
		return;
	}
	if (frm->opcode == Protocols.WebSocket.FRAME_CONTINUATION) {
		object prev = m_delete(conn, "continuation");
		if (!prev) {werror("Continuation frame without unfinished frame! %O\n", frm); return;} //Protocol error.
		frm->data = prev->data + frm->data;
		frm->opcode = prev->opcode;
		//And carry on. Anything else that needs to be combined?
	}
	if (!frm->fin) {
		//There's more content after this. Most likely, the JSON body is too large to fit, so
		//it's been broken across two or more frames.
		if (frm->opcode != Protocols.WebSocket.FRAME_TEXT) {werror("Unsupported frame type %O\n", frm); return;} //Sending me a big image or something? I dunno.
		conn->continuation = frm;
		return;
	}
	mixed data;
	if (catch {data = Standards.JSON.decode(frm->text);}) return; //Ignore frames that aren't text or aren't valid JSON
	if (!stringp(data->cmd)) return;
	if (data->cmd == "init")
	{
		object handler = G->G->websocket_types[data->type];
		#ifndef STILLEBOT_HTTP_TIMINGS
		if (string other = !handler->?valid_on_inactive_bot && !is_active && get_active_bot()) {
			//If we are definitely not active and there's someone who is,
			//send the request over there instead. Browsers don't all follow
			//302 redirects for websockets, and even if they did, session and
			//login information would be lost (since the websocket would be
			//going to an unrelated origin). So instead, we notify the client
			//of the situation. This DOES mean that we have to give the JS the
			//session cookie, but that's only a minor security issue - you'd
			//have to know how to retrieve that, and then use it to gain access
			//to the real server. In theory, the transfer cookie could be some
			//completely separate identifier, which we first stash into the DB
			//somewhere before notifying the client; this would be valid for
			//some extremely short duration, after which the client would be
			//told "redirect back to default".
			conn->sock->send_text(Standards.JSON.encode(([
				"cmd": "*DC*",
				"error": "This bot is not active, see other",
				"redirect": other,
				"xfr": conn->session->cookie,
			])));
			conn->sock->close();
			return;
		}
		#endif
		//Initialization is done with a type and a group.
		//The type has to match a module ("inherit websocket_handler")
		//The group has to be a string or integer.
		if (conn->type) return; //Can't init twice
		if (!handler) return; //Ignore any unknown types.
		//If this socket was redirected from a different node, it will include a
		//session transfer cookie. (See above; currently, a "transfer cookie" is
		//just the session cookie itself, but that may change.)
		if (stringp(data->xfr) && data->xfr != conn->session->cookie) {
			conn->session = ({frm});
			G->G->DB->load_session(data->xfr)->then() { //TODO: Deduplicate with below?
				array pending = conn->session;
				conn->session = __ARGS__[0];
				ws_msg(pending[*], conn);
			};
			return;
		}
		[object channel, string grp] = handler->split_channel(data->group);
		//Allow external clients to connect to eg "somegroup#rosuav" when they actually want
		//"somegroup#49497888". This allows more convenient API access.
		if (channel) data->group = grp + "#" + channel->userid;
		//NOTE: Don't save the channel object itself here, in case code gets
		//updated. We want to fetch up the latest channel object whenever it's
		//needed. But it'll be useful to synchronize the group, regardless of
		//whether it was requested by name or ID.
		if (string err = handler->websocket_validate(conn, data)) {
			conn->sock->send_text(Standards.JSON.encode((["cmd": "*DC*", "error": err])));
			conn->sock->close();
			return;
		}
		string group = (stringp(data->group) || intp(data->group)) ? data->group : "";
		conn->type = data->type; conn->group = group;
		handler->websocket_groups[group] += ({conn->sock});
		string uid = conn->session->user->?id;
		if (object h = uid && uid != "0" && uid != "3141592653589793" && G->G->websocket_types->prefs) {
			//You're logged in. Provide automated preference synchronization.
			h->websocket_groups[conn->prefs_uid = uid] += ({conn->sock});
			call_out(h->websocket_cmd_prefs_send, 0, conn, ([]));
		}
		//For statistical purposes, count concurrent websockets and establish a high water mark.
		int socks = concurrent_websockets();
		//NOTE: Ideally, this would be an atomic set-to-max. It currently isn't, but this is unlikely to cause issues.
		if (socks > G->G->serverstatus_statistics->websocket_hwm) G->G->serverstatus_statistics->websocket_hwm = socks;
	}
	if (data->cmd == "subscribe") {
		if (!conn->type) return; //Subscribing has to happen AFTER the base initialization.
		//Not all socket types are valid for subscriptions.
		object handler = G->G->websocket_types[data->type];
		if (!handler || !handler->subscription_valid) return;
		//Subscriptions currently require and assume that there is a channel (maybe demo).
		//First get the channel for the main group.
		object channel = handler->split_channel(conn->group)[0];
		//If the subscription group has a hash sign, the channel ID after it must agree with
		//the one for the main group. If it doesn't, implicitly connect to the same channel.
		if (has_value(data->group, '#')) {
			sscanf(data->group, "%s#%d", data->group, int chanid);
			if (channel && chanid != channel->userid) return; //Mismatch.
			if (!channel) channel = G->G->irc->id[(int)chanid];
		}
		if (!channel) return;
		data->group += "#" + channel->userid;
		//Validate the subscription the same way that the regular group is validated, but
		//on failure, don't kick, just report the failed subscription.
		if (string err = handler->websocket_validate(conn, data)) {
			conn->sock->send_text(Standards.JSON.encode((["cmd": "subfailed", "error": err])));
			return;
		}
		conn->subscription_type = data->type; conn->subscription_group = data->group;
		handler->websocket_groups[data->group] += ({conn->sock});
		//Quick hack: Ensure that the subscribe message itself is handled by the subscription type.
		data->cmd = data->type + "_" + data->cmd;
	}
	if (data->cmd == "error") {
		//TODO: Have a way to enable and disable this so it only shows up for self
		werror("JS error from sock %s:%s:\n%s:%d:%d: %s\n",
			conn->type || "(null)", (string)(conn->group || "(null)"),
			data->source || "(null)", data->line, data->col, data->msg || "(null)",
		);
	}
	if (!data->cmd) return; //Malformed message.
	//Some messages are specially-prefixed to send them to a specific module. These may even
	//be available before initialization, although that's not recommended. Note that cmdedit
	//requests are likely to require the channel ID to have been recorded, which WILL demand
	//that the init message be previously sent successfully.
	//TODO maybe: Have a separate mapping of secondary websocket types, currently just the
	//same websocket_types mapping but filtered to those that are subscription_valid
	if (object handler = sscanf(data->cmd, "%s_", string prefix) && G->G->websocket_types[prefix]) {
		if (handler->subscription_valid) {handler->websocket_msg(conn, data); return;}
		//Otherwise fall through and let the type handle it.
	}
	if (object handler = G->G->websocket_types[conn->type]) handler->websocket_msg(conn, data);
	else write("Message to unknown type %O: %O\n", conn->type, data);
}

void ws_close(int reason, mapping conn)
{
	if (function f = bounce(this_function)) {f(reason, conn); return;}
	if (object handler = G->G->websocket_types[conn->type]) {
		handler->websocket_groups[conn->group] -= ({conn->sock});
		handler->websocket_gone(conn);
	}
	if (object handler = conn->prefs_uid && G->G->websocket_types->prefs) //Disconnect from preferences
		handler->websocket_groups[conn->prefs_uid] -= ({conn->sock});
	if (object handler = G->G->websocket_types[conn->subscription_type])
		handler->websocket_groups[conn->subscription_group] -= ({conn->sock});
	m_delete(conn, "sock"); //De-floop
}

void ws_handler(array(string) proto, Protocols.WebSocket.Request req)
{
	if (function f = bounce(this_function)) {f(proto, req); return;}
	if (req->not_query != "/ws")
	{
		req->response_and_finish((["error": 404, "type": "text/plain", "data": "Not found"]));
		return;
	}
	//Lifted from Protocols.HTTP.Server.Request since, for some reason,
	//this isn't done for WebSocket requests.
	if (req->request_headers->cookie)
		foreach (MIME.decode_headerfield_params(req->request_headers->cookie); ; ADT.OrderedMapping m)
			foreach (m; string key; string value)
				if (value) req->cookies[key] = value;
	//End lifted from Pike's sources
	string remote_ip = req->get_ip(); //Not available after accepting the socket for some reason
	Protocols.WebSocket.Connection sock = req->websocket_accept(0);
	mapping conn = (["sock": sock, //Minstrel Hall style floop
		"session": ({ }), //Queue of requests awaiting the session
		"remote_ip": remote_ip,
		"hostname": deduce_host(req->request_headers),
	]);
	sock->set_id(conn);
	G->G->DB->load_session(req->cookies->session)->then() {
		array pending = conn->session;
		conn->session = __ARGS__[0];
		if (sizeof(pending)) ws_msg(pending[*], conn);
	};
	sock->onmessage = ws_msg;
	sock->onclose = ws_close;
}

void conduit_fallen_over() {
	werror("CONDUIT FALLEN OVER - active %O %O\n", is_active_bot(), get_active_bot());
	if (is_active_bot()) G->G->setup_conduit();
}

//NOTE: This UUID applies to the reference implementation only; set it to null to query your actual conduit ID
//(will slow down startup by a couple of seconds but otherwise have no impact).
@retain: string condid = "64e2637e-f5cf-43d6-a7ae-308fb623a0d3";
constant CONDUIT_KICK_TIMEOUT = 60; //If we haven't heard from the server in this many seconds, kick the conduit and restart.
multiset recent_raids = (<>);
__async__ void conduit_message(Protocols.WebSocket.Frame frm, mapping conn) {
	mixed data;
	if (catch {data = Standards.JSON.decode(frm->text);}) return; //Ignore frames that aren't text or aren't valid JSON
	string type = mappingp(data) && data->metadata->?message_type;
	//If it's been too long since a message came in, kick the conduit and start over
	remove_call_out(G->G->conduit_fallen_over);
	G->G->conduit_fallen_over = call_out(conduit_fallen_over, CONDUIT_KICK_TIMEOUT);
	//if (type == "session_keepalive") werror("Got WS msg: %O\n", data);
	switch (type) {
		case "session_welcome": { //New socket established. Associate with shard.
			mapping ret = await(twitch_api_request("https://api.twitch.tv/helix/eventsub/conduits/shards", ([]), ([
				"authtype": "app", "method": "PATCH", "json": ([
					"conduit_id": condid, "shards": ({([
						"id": "0", "transport": ([
							"method": "websocket",
							"session_id": G->G->active_conduit_shard_id = conn->shard_id = data->payload->session->id,
						]),
					])}),
				]),
			])));
			werror("* Conduit notifications active *\n"); //TODO: Check the response to make sure it really is successful
			break;
		}
		case "session_keepalive":
			//If another instance has added itself as the active shard, disconnect this one on next notification.
			if (conn->shard_id != G->G->active_conduit_shard_id) {
				werror("CLOSING OLD CONDUIT SHARD %O b/c %O active\n", conn->shard_id, G->G->active_conduit_shard_id);
				conn->sock->close();
				return;
			}
			break;
		case "session_reconnect": {
			if (!is_active_bot()) {
				//It appears that old conduit websockets are not kicked even when a replacement comes online.
				//As such, it is entirely possible to receive a reconnect signal on an inactive bot.
				//We ignore these messages, as they could cause partial hopping of the bot to another server;
				//if the other server is in fact down, there will need to be a different mechanism to finish
				//the hop.
				Stdio.append_file("conduit_reconnect.log", sprintf("%sIGNORED RECONNECT: %O\n", ctime(time()), data));
				break;
			}
			Stdio.append_file("conduit_reconnect.log", sprintf("%sRECONNECT: %O\n", ctime(time()), data));
			G->G->setup_conduit(data->payload->?session->?reconnect_url);
			break;
		}
		case "notification": { //Incoming notification. Send it to the appropriate module.
			mapping event = data->payload->?event; if (!mappingp(event)) return;
			string type = data->metadata->subscription_type + "=" + data->metadata->subscription_version;
			if (type == "channel.raid=1") {
				//Raids are a bit hacky. When one tracked channel raids another, this triggers
				//the same raid notification both as an outgoing and an incoming raid. Sometimes
				//we need to deduplicate. One option would be to use data->payload->subscription
				//to figure out whether we hooked this as an incoming or outgoing event, and send
				//the event on to modules separately for the two; the other option is to dedup
				//events based on the two IDs.
				string key = event->from_broadcaster_user_id + ":" + event->to_broadcaster_user_id;
				if (recent_raids[key]) {werror("Ignoring duplicate raid signal %O\n", key); return;}
				recent_raids[key] = 1;
				call_out(m_delete, 30, recent_raids, key);
			}
			object channel = G->G->irc->id[(int)event->broadcaster_user_id]; //Some events (eg raid) won't have a single channel, so this will be null
			foreach (G->G->eventhooks[type] || ([]); string name; function func)
				if (mixed ex = name != "" && catch (func(channel, event)))
					werror("Error in hook %s %O\n%s", name, event, describe_backtrace(ex));
			break;
		}
		default: werror("Got unknown WS message: %O\n", data); break;
	}
}

void conduit_closed(int reason, mapping conn) {werror("CONDUIT CONNECTION GONE: %O\n", conn); m_delete(conn, "sock");}

__async__ void setup_conduit(string|void url) {
	Stdio.append_file("conduit_reconnect.log", sprintf("%sCONNECT on %s bot [%s]\n%s\n\n", ctime(time()), is_active_bot() ? "active" : "inactive", get_active_bot(), describe_backtrace(backtrace())));
	if (!condid) { // or if something fails?
		mapping cond = await(twitch_api_request("https://api.twitch.tv/helix/eventsub/conduits", ([]), (["authtype": "app"])));
		if (!sizeof(cond->data)) {
			mapping conduit = await(twitch_api_request("https://api.twitch.tv/helix/eventsub/conduits", ([]), ([
				"authtype": "app", "json": (["shard_count": 1]),
			])));
			
		} else condid = cond->data[0]->id;
	}
	Protocols.WebSocket.Connection conn = Protocols.WebSocket.Connection();
	conn->connect(url || "wss://eventsub.wss.twitch.tv/ws?keepalive_timeout_seconds=" + (CONDUIT_KICK_TIMEOUT - 5)); //Will establish TCP and TLS synchronously, then HTTP and WS asynchronously
	conn->set_id((["sock": conn]));
	conn->onmessage = conduit_message;
	conn->onclose = conduit_closed;
}

__async__ void establish_hook_notification(string|int channelid, string hook, mapping|void cond) {
	//TODO: If we don't have a condid yet, queue the request
	//HACK: If the channelid is a string, and cond is specified, they are allowed to be
	//desynchronized. This can be useful but be cautious with it.
	await(G->G->eventhooks_ready);
	if (G->G->eventhooks[hook][?""][?(string)channelid]) return; //Already got the subscription.
	sscanf(hook, "%s=%s", string type, string version);
	//Note that, even if the eventsub claims that non-app auth is valid, that isn't true on
	//conduits, and so we will *always* use app auth here.
	mapping ret = await(twitch_api_request("https://api.twitch.tv/helix/eventsub/subscriptions", ([]), ([
		"authtype": "app",
		"json": ([
			"type": type, "version": version,
			"condition": cond || (["broadcaster_user_id": (string)channelid]),
			"transport": ([
				"method": "conduit",
				"conduit_id": condid,
			]),
		]),
		"return_errors": 1,
	])));
	//Quick dump of failure responses. We shouldn't normally see them.
	if (ret->status) werror("Hook not established for %O %O\n%O\n", channelid, hook, ret);
	else G_G_("eventhooks", hook, "")[(string)channelid] = 1; //Don't readd the same hook twice
}

@hook_database_settings: void kick_when_inactive(mapping settings) {
	//Delay this till we have access to credentials
	if (!G->G->cheeremotes) twitch_api_request("https://api.twitch.tv/helix/bits/cheermotes")->then() {
		mapping c = G->G->cheeremotes = ([]);
		foreach (__ARGS__[0]->data, mapping em) c[lower_case(em->prefix)] = em;
		//Hack to enable fakecheers to look like emotes
		c->fakecheer = c->cheerwhal;
	};
	int now_active = is_active_bot();
	werror("kick_when_inactive: was %O now %O\n", is_active, now_active);
	if (now_active && !is_active) call_out(reconnect, 0); //Just become active? Make sure we're connected.
	if (!now_active) remove_call_out(G->G->conduit_fallen_over);
	is_active = now_active;
	string other = !is_active && get_active_bot();
	if (!other) return; //We're active (or uncertain), don't kick clients.
	foreach (G->G->websocket_groups; string type; mapping groups) {
		if (type == "prefs") continue; //Prefs sockets are also elsewhere and might well be valid on inactive
		object handler = G->G->websocket_types[type];
		if (handler->?valid_on_inactive_bot) continue; //This socket type shouldn't be disconnected.
		foreach (groups; string group; array socks)
			foreach (socks, object sock) {
				mapping conn = sock && sock->query_id();
				if (!conn || !mappingp(conn->session)) continue;
				if (sock->state == 1) sock->send_text(Standards.JSON.encode(([
					"cmd": "*DC*",
					"error": "This bot is deactivating, see other",
					"redirect": other,
					"xfr": conn->session->cookie,
				])));
			}
	}
}

__async__ void reconnect() {
	reconnection_in_progress = Concurrent.Promise();
	array channels = await(G->G->DB->query_ro(#"
		select stillebot.botservice.twitchid as userid, login, display_name, coalesce(data, '{}') as data
		from stillebot.botservice left join stillebot.config
		on stillebot.botservice.twitchid = stillebot.config.twitchid and keyword = 'botconfig'
		where deactivated is null"));
	if (sizeof(channels)) {
		sort(channels->login, channels); //Default to sorting affabeck by username
		sort(-channels->data->connprio[*], channels);
	}
	//EventSub provides chat and notifications for most channels; in order to support
	//legacy channels, we connect via IRC. A legacy channel is one for which:
	//1) we lack "channel:bot" permission; and
	//2) the bot's user is not a moderator.
	//In theory, other moderators could be used, if we have the right permissions, but
	//currently only the bot's primary user is checked for this.
	//Note that, for convenience, we still use G->G->irc as our method of channel lookups.
	//It's just that some of them don't actually have literal IRC connections feeding data
	//to these objects.
	array swords = await(get_helix_paginated("https://api.twitch.tv/helix/moderation/channels", (["user_id": (string)G->G->bot_uid])));
	G->G->bot_carries_sword = (multiset)(array(int))swords->broadcaster_id;
	mapping irc = (["channels": ([]), "id": ([])]);
	//CJA 20260504: For some reason, a lot of CPU time is spent around here, but only if the
	//most recently-awaited promise returned a large amount of data. (Internally, this makes a
	//function call with a very large parameter, slowing down backtrace generation.) Adding a
	//dummy await of a simple integer drastically speeds up everything that follows.
	mapping commands = await(G->G->DB->preload_commands(channels->userid));
	werror("Speeding up connections, this should be a one: %O\n", await(Concurrent.resolve(1)));
	foreach (channels, mapping cfg) {
		object c = channel(cfg, commands[cfg->userid] || ({ }));
		irc->channels[c->name] = c;
		irc->id[c->userid] = c;
	}
	G->G->irc = irc;
	if (array waiting = m_delete(G->G, "awaiting_irc_loaded")) waiting(); //Notify everyone who's waiting for the channel list.
	array channel_names = ({ });
	foreach (irc->id;; object channel)
		if (channel->need_irc) channel_names += ({"#" + channel->login});
	//As of 20260320, we need IRC for ~27% of channels.
	werror("Need IRC for %d channels, can skip for %d\n", sizeof(channel_names), sizeof(channels) - sizeof(channel_names));
	object connected = irc_connect(([
		"join": channel_names,
		"capabilities": "membership tags commands" / " ",
		//"verbose": 1, "force_reconnect": 1,
	]));
	werror("Now connecting: %O queue %O\n", connection_cache->rosuav, connection_cache->rosuav->queue);
	if (is_active && !G->G->args["no-conduit"]) setup_conduit(); //Asynchronously establish event hooks too
	irc_connections[0] = await(connected);
	mapping opt = irc_connections[0]->options;
	werror("IRC now connected: %O --> %O\n", opt->user, opt->join);
	reconnection_in_progress->success(1);
	reconnection_in_progress = 0;
}

@hook_credentials_changed: void kick_voice_on_auth_change(mapping cred) {
	//If the user that just reauthenticated is an active bot voice, reconnect.
	//Note that this comes in two forms depending on whether it's a shard voice
	//or an alternate voice.
	werror("Got credentials for %O/%O\n", cred->userid, cred->login);
	if (cred->userid == G->G->bot_uid) {
		//If the bot's primary auth has changed, or any of the voices used for sharding, do a full
		//reconnect and reestablish them all.
		werror("Reconnecting due to credentials change for %O/%O\n", cred->userid, cred->login);
		reconnect();
	} else if (object|array conn = m_delete(irc_connections, (string)cred->userid)) {
		//Otherwise, if we're connected to that voice (note that this is also true of shard voices
		//so we need to check for that first), kick the connection and let it be resumed later.
		//Now, things get a bit awkward. If conn is an object, we have a connection, so we need to
		//kick it; but if it's an array, we might be half way through connecting, but that might
		//just fail. For simplicity's sake, I'm going to discard any pending messages in that case,
		//since the most likely cause is that a voice got deauthed; people will just retrigger the
		//messages after reauthing anyway.
		werror("Kicking voice credentials for %O/%O\n", cred->userid, cred->login);
	}
}

//DEPRECATED. This should not be used anywhere - it's a low-level tool for sending system messages as
//the bot's intrisic voice, but to an arbitrary channel. Instead, since messages should generally only
//be sent to channels where the bot is active, use the channel object's send() method.
void send_message(string chan, string msg) {if (irc_connections[0]) irc_connections[0]->send(chan, msg);}

void xfr_in(mapping resets) {
	//Merge the incoming resets with any we already have
	foreach (resets; string chanid; array msgs) {
		resets[(int)chanid] += msgs;
	}
}

mapping xfr_out() {
	mapping ret = (mapping(string:mixed))stream_reset_messages; //JSON requires string keys
	m_clear(stream_reset_messages);
	return ret;
}

__async__ void setup_http_server() {
	string http_address = G->G->instance_config->http_address;
	if (mixed ex = http_address && http_address != "" && catch {
		int use_https = has_prefix(http_address, "https://");
		string listen_addr = "::"; //By default, listen on IPv4 and IPv6
		int listen_port = use_https ? 443 : 80; //Default port from protocol
		sscanf(http_address, "http%*[s]://%*s:%d", listen_port); //If one is set for the dest addr, use that
		//Or if there's an explicit listen address/port set, use that.
		if (string listen = G->G->instance_config->listen_address) {
			if (sscanf(listen, "http://%s", listen)) use_https = 0; //Use this when encryption is done outside of the bot (no cert here, but external addresses still use https).
			sscanf(listen, "%s:%s", listen_addr, listen);
			sscanf(listen, "%d", listen_port);
		}

		#ifdef STILLEBOT_HTTP_TIMINGS
		//Hack: Timing tests are done with a duplicated bot, run it on a separate port
		listen_port = 9876;
		#endif
		if (listen_port * (use_https ? -1 : 1) != G->G->httpserver_port_used) {
			//Port or SSL status has changed. Force the server to be restarted.
			if (object http = m_delete(G->G, "httpserver")) http->close();
			G->G->httpserver_port_used = listen_port * (use_https ? -1 : 1);
			werror("Resetting HTTP server.\n");
		}

		if (G->G->httpserver) G->G->httpserver->callback = http_handler;
		else if (!use_https) G->G->httpserver = Protocols.WebSocket.Port(http_handler, ws_handler, listen_port, listen_addr);
		else
		{
			//TODO: If no sugarmill keyfob available, report lack of SSL availability, don't stall out
			//(Allow an autogenerated? Or just reject SSL and insist on an unencrypted connection?)
			object pem = await(request_certificate("stillebot.com"));
			G->G->httpserver = Protocols.WebSocket.SSLPort(http_handler, ws_handler, listen_port, listen_addr,
				pem->get_private_key(), pem->get_certificates());
			register_ssl_certificate("stillebot.com", G->G->httpserver->ctx);
			//To enable SNI, have another keypair with these names. The above
			//certificate will be used for all connections that do not stipulate
			//a servername found in the local key's CN or SAN.
			await(provide_ssl_certificate(G->G->instance_config->local_address, G->G->httpserver->ctx));
		}
	})
	{
		werror("NO HTTP SERVER AVAILABLE\n%s\n", describe_backtrace(ex));
		werror("Continuing without.\n");
		//Ensure that we don't accidentally use something unsafe (eg if it's an SSL issue)
		if (object http = m_delete(G->G, "httpserver")) catch {http->close();};
	}
}

protected void create(string name) {
	::create(name);
	add_constant("send_message", send_message); //Deprecated.
	G->G->establish_hook_notification = establish_hook_notification;
	G->G->setup_conduit = setup_conduit; //Reestablish after disconnect.
	if (!G->G->irc) G->G->irc = (["channels": ([]), "id": ([])]);
	#if constant(INTERACTIVE)
	return;
	#endif
	is_active = is_active_bot(); //Cache it - we'll check this a lot
	werror("Initializing: active %O\n", is_active);
	if (mixed id = m_delete(G->G, "http_session_cleanup")) remove_call_out(id);
	session_cleanup();
	register_bouncer(ws_handler); register_bouncer(ws_msg); register_bouncer(ws_close);
	G->G->on_botservice_change = reconnect;
	reconnect();
	setup_http_server();
}
