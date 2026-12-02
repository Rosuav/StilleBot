//Build code into this file to be able to quickly and easily run it using "stillebot --exec=fn"
inherit annotated;

@retain: mapping postgres_log_messages = ([]);

//Collision form: Two simultaneous inserts into the commands table.
int(1bit) handle_command_collision(array(string) errors) {
	int twitchid; string cmdname;
	foreach (errors, string line)
		if (sscanf(line, "DETAIL:  Key (twitchid, cmdname)=(%d, %[^)]) already exists.", twitchid, cmdname)) break;
	if (!twitchid) return 0;
	postgres_log_messages->pause_notifications = 1;
	spawn_task(resolve_command_collision(twitchid, cmdname));
}

__async__ void resolve_command_collision(int twitchid, string cmdname) {
	mixed ex = catch {
		//To resolve this sort of collision, we first mark ALL conflicting commands
		//as inactive. This should get replication working again.
		mapping each = await(G->G->DB->for_each_db(#"update stillebot.commands
			set active = false
			where twitchid = :twitchid and cmdname = :cmdname and active = true
			returning id, created",
			(["twitchid": twitchid, "cmdname": cmdname])));
		//Remap ([host: ({([info...])}), ...]) into ({(["host": host, info...]), ...})
		//array dbs = values(each)[*][0][*] | (["host": indices(each)[*]])[*];
		//Or, since in this case we don't actually care which host it's on:
		array dbs = values(each) * ({ }); //Just flatten them into a simple array.
		sort(dbs->created, dbs);
		//Then, we take the one command that happened the latest, and mark it as active.
		//This can be done on any database and will be replicated out correctly.
		//TODO: Can we wait until replication has indeed happened? For now, just sticking
		//in a nice long delay.
		await(task_sleep(5));
		G->G->DB->query_rw("update stillebot.commands set active = true where id = :id",
			(["id": dbs[-1]->id]));
		Stdio.append_file("postgresql_conflict_resolution.log",
			sprintf("=====\n%sCONFLICT: stillebot.commands\n%O\nResolved.\n",
				ctime(time()), each));
	};
	postgres_log_messages->pause_notifications = 0;
}

//Collision form: Two reports of the same user id / login sighting
int(1bit) handle_sighting_collision(array(string) errors) {
	int twitchid; string login, bot;
	foreach (errors, string line)
		if (sscanf(line, "DETAIL:  Key (twitchid, login, bot)=(%d, %[^,], %[^)]) already exists.", twitchid, login, bot)) break;
	if (!twitchid) return 0;
	werror("RESOLVING %O %O %O\n", twitchid, login, bot);
	//We resolve this on the fast DB, but read-write. Maybe this should go inside database.pike?
	G->G->DB->pg_connections[G->G->DB->fastdb]->conn->transaction(__async__ lambda(function query) {
		await(query("delete from stillebot.user_login_sightings where twitchid = :id and login = :login and bot = :bot",
			(["id": twitchid, "login": login, "bot": bot])));
	});
}

void log_readable(string line) {
	if (postgres_log_messages->pause_notifications) return;
	/* Interesting lines:
	%*[-0-9 :.AESDT] [%d] rosuav@stillebot LOG:  starting logical decoding for slot "multihome"
	-- Record the pid, this is the current worker pid
	%*[-0-9 :.AESDT] [%d] ERROR:  duplicate key value violates unique constraint "commands_twitchid_cmdname_idx"
	-- If the PID is the current worker pid, we have a replication failure. The precise error will need
	   specific handling; if it's an unknown error, report loudly (The Kick?).
	%*[-0-9 :.AESDT] [%d] DETAIL:  Key (twitchid, cmdname)=(49497888, fight) already exists.
	-- Further information about the same replication failure, will be important
	%*[-0-9 :.AESDT] [%d] CONTEXT:  processing remote data for replication origin "pg_17593" during message type "INSERT" for replication target relation "stillebot.commands" in transaction 10025, finished at 0/529C778
	%*[-0-9 :.AESDT] [%*d] LOG:  background worker "logical replication worker" (PID %d) exited with exit code 1
	-- This indicates replication failure. Make this the moment to report.
	*/
	//Note: If we get any of the intermediate lines but don't have the worker pid, save them,
	//keyed by pid, and use the closer message to tell us which to retrieve.
	sscanf(line, "%*[-0-9 :.AESDT][%d] %s", int pid, string msg);
	if (!msg) return; //Uninteresting.
	if (msg == "LOG:  starting logical decoding for slot \"multihome\"") {
		werror(">>> PG <<< Worker PID is %d [%O]\n", pid, line);
		G->G->postgres_log_messages = postgres_log_messages = ([]); //No need to retain any old data
		postgres_log_messages->current_worker_pid = pid;
	} else if (sscanf(msg, "LOG:  background worker \"logical replication worker\" (PID %d) exited with exit code %d",
			int workerpid, int exitcode) && exitcode) { //Only report if exitcode parsed and is nonzero
		foreach (postgres_log_messages[workerpid] || ({ }), string line) {
			if (line == "ERROR:  duplicate key value violates unique constraint \"commands_twitchid_cmdname_idx\"")
				if (handle_command_collision(postgres_log_messages[workerpid])) return;
			if (line == "ERROR:  duplicate key value violates unique constraint \"user_login_sightings_pkey\"")
				if (handle_sighting_collision(postgres_log_messages[workerpid])) return;
		}
		//If we get here, there was some sort of unknown error. Report loudly.
		//TODO: Fire an audio alert in prod.
		werror(">>> PG <<< Worker PID %d failed\n", workerpid);
		werror("%{%s\n%}", postgres_log_messages[workerpid] || ({ }));
		werror(">>> PG <<< End worker failure\n", workerpid);
	} else if (!postgres_log_messages->current_worker_pid || pid == postgres_log_messages->current_worker_pid) {
		postgres_log_messages[pid] += ({msg});
	}
}

void start_inotify() {
	object inot = G->G->inotify = System.Inotify.Instance();
	inot->set_nonblocking();
	string logfn = "/var/log/postgresql/postgresql-16-main.log";
	Stdio.File log = Stdio.File(logfn);
	log->seek(0, Stdio.SEEK_END);
	log->set_nonblocking();
	string buf = "";
	inot->add_watch(logfn, System.Inotify.IN_MODIFY) {
		[int event, int cookie, string path] = __ARGS__;
		buf += log->read(); //TODO: What if there's too much for a single nonblocking read?
		while (sscanf(buf, "%s\n%s", string line, buf))
			G->G->postgres_log_readable(String.trim(line));
		//Any remaining partial line can be left in buf for next time.
	};
}

@"Monitor the PostgreSQL log for evidence of conflicts":
int pgmonitor() {
	G->G->postgres_log_readable = log_readable;
	if (!G->G->inotify) start_inotify();
	return -1;
}

@"Fix someone's Ko-fi donation name on the leaderboard":
__async__ void fix_kofi_name() {
	//TODO: Control this with args, don't just hard-code stuff
	mapping stats = await(G->G->DB->load_config(54212603, "subgiftstats"));
	foreach (stats->allkofi, mapping gift) {
		if (gift->giver->user_id == "email@address.example") {
			write("Found %O\n", gift);
			mapping user = await(get_user_info("actualusername", "login"));
			gift->giver->user_id = user->id;
			gift->giver->login = gift->giver->displayname = user->display_name;
		}
	}
	await(G->G->DB->save_config(54212603, "subgiftstats", stats));
}

@"Update the database schema":
Concurrent.Future dbupdate() {return G->G->DB->create_tables();}

@"Look up someone's previous names":
__async__ void lookup() {
	array(string) names = G->G->args[Arg.REST];
	foreach (names, string name) {
		int uid;
		catch {uid = await(get_user_id(name));};
		if (!uid) uid = (int)name; //Allow lookups of IDs too
		if (!uid) {write(name + ": Not found\n"); continue;}
		write("%s: UID %d\n", name, uid);
		array times = await(G->G->DB->query_ro("select login, min(sighted) from stillebot.user_login_sightings where twitchid = :id group by login order by 2",
			(["id": uid])));
		if (G->G->args->times) foreach (times, mapping t) write("[%s] %s\n", t->sighted, t->login);
		else write(name + ": " + times->login * ", " + "\n");
	}
}

@"Watch a channel for setup changes (currently just cat/title) or going online/offline":
__async__ void watch() {
	array(string) names = G->G->args[Arg.REST];
	if (!sizeof(names)) {werror("Need a username\n"); return;}
	array ids = await(Concurrent.all(get_user_id(names[*])));
	array prev = allocate(sizeof(ids));
	while (1) {
		array data = await(get_helix_paginated("https://api.twitch.tv/helix/streams", (["user_id": (array(string))ids])));
		multiset online = (multiset)data->user_id;
		foreach (ids; int i; int id) {
			mapping data = await(twitch_api_request("https://api.twitch.tv/helix/channels?broadcaster_id=" + id));
			mapping setup = data->data[0];
			string cur = (online[setup->broadcaster_id] ? "[online] " : "[offline] ") + setup->game_name + ": " + setup->title;
			if (cur != prev[i]) {
				write(names[i] + ": " + string_to_utf8(cur) + "\n");
				if (prev[i]) Process.create_process(({"vlc", "/home/rosuav/Music/The Kick-Q3Kvu6Kgp88.webm"}));
				prev[i] = cur;
			}
		}
		sleep(60);
	}
}

@"Test MustardScript parsing and reconstitution":
__async__ void script() {
	//Rather than actually load up all the builtins, just make sure the names can be validated.
	//List is correct as of 20260511.
	constant builtin_names = ({"argsplit", "calc", "cast", "chan_alertbox", "chan_errors", "chan_form", "chan_giveaway", "chan_goals", "chan_labels", "chan_minigames", "chan_monitors", "chan_notify", "chan_obs", "chan_pointsrewards", "chan_rewards", "chan_rt", "chan_share", "chan_snoozeads", "chan_streamsetup", "cmdmgr", "hypetrain", "log", "nowlive", "participant", "quote", "raidfinder", "renamed", "setvar", "shoutout", "streamsetup", "tz", "uptime", "uservars"});
	G->G->builtins = mkmapping(builtin_names, allocate(sizeof(builtin_names), 1));
	G->bootstrap("modules/cmdmgr.pike");
	object mustard = G->bootstrap("modules/mustard.pike");
	foreach (G->G->args[Arg.REST], string arg) await(mustard->run_test(arg, G->G->args->q));
}

__async__ void sublist() {
	int uid = (int)await(get_user_id("profoundrice"));
	array subs = await(get_helix_paginated("https://api.twitch.tv/helix/subscriptions",
		(["broadcaster_id": (string)uid]),
		(["Authorization": uid])));
	array follows = await(get_helix_paginated("https://api.twitch.tv/helix/channels/followers",
		(["broadcaster_id": (string)uid]),
		(["Authorization": uid])));
	werror("Total: %d subs, %d followers\n", sizeof(subs), sizeof(follows));
	multiset following = (multiset)follows->user_id;
	array foll = ({ }), nonfoll = ({ });
	foreach (subs, mapping user) {
		if (following[user->user_id]) foll += ({user->user_name});
		else nonfoll += ({user->user_name});
	}
	werror("Search complete. %d following, %d not following.\n", sizeof(foll), sizeof(nonfoll));
	Stdio.write_file("following.txt", string_to_utf8(foll * "\n"));
	Stdio.write_file("notfollowing.txt", string_to_utf8(nonfoll * "\n"));
	following = (multiset)follows->user_login;
	array lines = Stdio.read_file("../Downloads/subscriber-list.csv") / "\n";
	int nfoll, nnotfoll;
	foreach (lines; int i; string l) {
		if (!i) {lines[i] += ",Following"; continue;}
		if (l == "") continue;
		sscanf(l, "%[^,],", string user);
		if (following[user]) {nfoll++; lines[i] += ",true";}
		else {nnotfoll++; lines[i] += ",false";}
	}
	Stdio.write_file("subscriber-list-annotated.csv", lines * "\n");
	write("Foll %d, not foll %d\n", nfoll, nnotfoll);
}

__async__ void credentials() {
	array(string) users = G->G->args[Arg.REST];
	if (!sizeof(users)) write("Usage: pike stillebot --exec=credentials user [user] [user]\n");
	while (!G->G->user_credentials_loaded) sleep(0.125);
	foreach (users, string user) {
		mapping creds = G->G->user_credentials[user];
		if (!creds) write("%s: No credentials stored\n", user);
		else {
			write("%s: Validated %ds ago, scopes %s\n", user, time() - creds->validated, creds->scopes * ", ");
			if (creds->missing) write("%s: MISSING SCOPES %s\n", user, creds->missing * ", ");
		}
	}
}

__async__ void scope_search() {
	array(string) scopes = G->G->args[Arg.REST];
	if (!sizeof(scopes)) write("Usage: pike stillebot --exec=scope-search scope [scope] [scope]\n");
	while (!G->G->user_credentials_loaded) sleep(0.125);
	foreach (G->G->user_credentials; int|string user; mapping creds) {
		if (intp(user)) continue; //Ignore the ones keyed by UID and just check by username
		array have = creds->scopes & scopes;
		if (sizeof(have)) write("%s:%{ %s%}\n", user, have);
	}
}

__async__ void hullcrop() {
	int channel = 1234679646;
	//list_channel_files but with the actual content
	array files = await(G->G->DB->query_ro(
		"select id, metadata, data from stillebot.uploads where channel = :channel and expires is null",
		(["channel": channel]),
	));
	function find_convex_hull = G->bootstrap("modules/convexhull.pike")->find_convex_hull;
	mapping hulls = ([]);
	foreach (files, mapping file) {
		mapping img = Image.ANY._decode(file->data);
		//Autocrop to convex hull
		array hull = find_convex_hull(img);
		if (!hull) continue;
		hulls[file->id] = hull;
		//Find the extents of the hull. These will become our crop border.
		array bounds = hull[0] * 2;
		foreach (hull, [int x, int y]) {
			if (x < bounds[0]) bounds[0] = x;
			if (y < bounds[1]) bounds[1] = y;
			if (x > bounds[2]) bounds[2] = x;
			if (y > bounds[3]) bounds[3] = y;
		}
		if (bounds[0] || bounds[1] || bounds[2] < img->xsize - 1 || bounds[3] < img->ysize - 1) {
			if (img->format == "image/webp")
				file->data = Image.WebP.encode(img->image->copy(@bounds), (["alpha": img->alpha->copy(@bounds)]));
			else {
				file->data = Image.PNG.encode(img->image->copy(@bounds), (["alpha": img->alpha->copy(@bounds)]));
				file->metadata->mimetype = "image/png";
			}
			werror("%s: Cropping from (%d,%d) to (%d,%d)-(%d,%d)\n", file->id, img->xsize, img->ysize, @bounds);
			await(G->G->DB->update_file(file->id, file->metadata, file->data));
		}
	}
	//Add hulls to all Things.
	mapping monitors = await(G->G->DB->load_config(channel, "monitors", ([]), 1));
	foreach (monitors; string id; mapping info) {
		if (info->type != "pile") continue;
		foreach (info->things, mapping thing) foreach (thing->images, mapping image) {
			sscanf(image->url, "https://mustardmine.com/upload/%s", string fileid);
			if (!fileid) continue;
			if (hulls[fileid]) {
				image->hull = hulls[fileid];
				thing->shape = "hull";
			}
		}
	}
	await(G->G->DB->save_config(channel, "monitors", monitors));
}

//Draw a green line from P to Q, leaving existing red and blue components untouched.
//This will turn black into green, red into yellow, etc.
void green_pixel(Image.Image img, int x, int y) {
	array col = img->getpixel(x, y);
	col[1] = 255;
	img->setpixel(x, y, @col);
}
void green_line(Image.Image img, array P, array Q) {
	int dx = P[0] - Q[0], dy = P[1] - Q[1];
	if (!dx && !dy) {green_pixel(img, @P); return;} //Degenerate line. Just set the pixel itself.
	if (abs(dx) > abs(dy)) {
		int epsilon = abs(65536 * dy / dx);
		int xsign = dx > 0 || -1, ysign = dy > 0 || -1;
		int y = Q[1], frac = 32768;
		for (int x = Q[0]; x != P[0]; x += xsign) {
			green_pixel(img, x, y);
			frac += epsilon;
			if (frac >= 65536) {frac -= 65536; y += ysign;}
		}
	} else {
		int epsilon = abs(65536 * dx / dy);
		int xsign = dx > 0 || -1, ysign = dy > 0 || -1;
		int x = Q[0], frac = 32768;
		for (int y = Q[1]; y != P[1]; y += ysign) {
			green_pixel(img, x, y);
			frac += epsilon;
			if (frac >= 65536) {frac -= 65536; x += xsign;}
		}
	}
}

__async__ void hullsimplify() {
	int channel = 49497888;
	//list_channel_files but with the actual content
	array files = await(G->G->DB->query_ro(
		"select id, metadata, data from stillebot.uploads where channel = :channel and expires is null",
		(["channel": channel]),
	));
	function find_convex_hull = G->bootstrap("modules/convexhull.pike")->find_convex_hull;
	mapping simplehulls = ([]);
	constant MIN_VERTEX_DISTANCE = 25; //Measured in pixels squared. No two adjacent vertices are allowed to be closer than this.
	foreach (files, mapping file) {
		//if (file->id != "a265a757-596b-4700-8ce8-02da303ffdef") continue;
		if (!has_prefix(file->metadata->mimetype || "*/*", "image/")) continue;
		werror("%s %O\n", file->metadata->mimetype, file->id);
		mapping img = Image.ANY._decode(file->data);
		array hull = find_convex_hull(img);
		if (!hull) continue;
		object|zero trace;
		//if (file->id != "a265a757-596b-4700-8ce8-02da303ffdef") trace = Image.Image(img->xsize, img->ysize); //Pick one to draw a trace for.
		//Start by drawing out the existing (complex) hull
		if (trace) for (int i = 1; i < sizeof(hull); ++i) trace->line(@hull[i-1], @hull[i], 255, 0, 0);
		//Find any two vertices that are too close, and drop one of them.
		//What we actually do here is find a consecutive chain of vertices such that adjacent pairs are all
		//within the minimum, and then we keep either the middle one, or the two endpoints, depending on
		//whether the endpoints are themselves within the distance. In the likely case where there are just
		//two vertices in the chain, we will keep the first vertex.
		if (trace) werror("[%3d/%-3d] %3d,%-4d\n", 0, sizeof(hull), @hull[0]);
		int CAP = img->xsize ** 2 + img->ysize ** 2; //It makes absolutely no sense to go past this distance
		int last_hull_size = sizeof(hull);
		array orig_hull = hull;
		//for (int MIN_VERTEX_DISTANCE = 1; MIN_VERTEX_DISTANCE < CAP; ++MIN_VERTEX_DISTANCE) //Test out different distance options
		{
		hull = orig_hull;
		int removed = 0;
		for (int i = 1; i < sizeof(hull); ++i) {
			int d2 = (hull[i][0] - hull[i-1][0]) ** 2 + (hull[i][1] - hull[i-1][1]) ** 2;
			if (trace) werror("[%3d/%-3d] %3d,%-4d %d\n", i, sizeof(hull), @hull[i], d2);
			if (d2 < MIN_VERTEX_DISTANCE) {
				int chain_start = i - 1;
				//Find the end of the chain. As soon as the distance exceeds the minimum, the chain
				//is over.
				for (++i; i < sizeof(hull); ++i) {
					int d2 = (hull[i][0] - hull[i-1][0]) ** 2 + (hull[i][1] - hull[i-1][1]) ** 2;
					if (trace) werror("[%3d/%-3d] %3d,%-4d %d CHAIN\n", i, sizeof(hull), @hull[i], d2);
					if (d2 >= MIN_VERTEX_DISTANCE) break;
				}
				int chain_end = i - 1;
				if (trace) werror("CHAIN LENGTH: %d\n", chain_end - chain_start + 1);
				//Should we keep both ends, or just the middle?
				d2 = (hull[chain_end][0] - hull[chain_start][0]) ** 2 + (hull[chain_end][1] - hull[chain_start][1]) ** 2;
				if (d2 < MIN_VERTEX_DISTANCE) {
					//Both ends are close together. In theory, this could be because the arc curves all the way
					//around the image and there's no hull to speak of; in that case, we'll probably create a
					//degenerate hull, and you'll do better to make a simple rectangle or circle. More likely,
					//this will happen when the chain is very short. Either way, we keep just one vertex - the
					//middle one, biased towards earlier. In the minimal case of just two nearby vertices, this
					//means we keep the first and discard the second.
					int keep = (chain_end + chain_start) / 2;
					hull = hull[..chain_start - 1] + ({hull[keep]}) + hull[chain_end + 1..];
					i = chain_start + 1;
				} else {
					//The ends are themselves some distance apart. Keep both ends, but nothing else.
					hull = hull[..chain_start] + hull[chain_end..];
					i = chain_start + 2;
				}
			}
		}
		if (sizeof(hull) < last_hull_size) werror("With min vertex distance %d, total hull size now %d\n", MIN_VERTEX_DISTANCE, sizeof(hull));
		last_hull_size = sizeof(hull);
		//Now draw over the old hull to show the new one.
		if (trace) {
			for (int i = 1; i < sizeof(hull); ++i)
				green_line(trace, hull[i-1], hull[i]);
			Stdio.write_file("trace.png", Image.PNG.encode(trace));
		}
		if (sizeof(hull) > 4) simplehulls[file->id] = hull; //Degenerate simplified hulls aren't worth keeping.
		//if (sizeof(hull) < 10) break;
		}
	}
	mapping monitors = await(G->G->DB->load_config(channel, "monitors", ([]), 1));
	foreach (monitors; string id; mapping info) {
		if (info->type != "pile") continue;
		foreach (info->things, mapping thing) foreach (thing->images, mapping image) {
			sscanf(image->url, "https://mustardmine.com/upload/%s", string fileid);
			if (!fileid) continue;
			if (simplehulls[fileid] && thing->shape == "hull")
				image->simplehull = simplehulls[fileid];
		}
	}
	await(G->G->DB->save_config(channel, "monitors", monitors));
}

@"This help information":
void help() {
	write("\nUSAGE: pike stillebot --exec=ACTION\nwhere ACTION is one of the following:\n");
	array names = indices(this), annot = annotations(this);
	sort(names, annot);
	foreach (annot; int i; multiset|zero annot)
		foreach (annot || (<>); mixed anno;)
			if (stringp(anno)) write("%-15s: %s\n", names[i], anno);
}

__async__ void delayed() {
	sleep(0.125);
	write("Delayed query\n");
	write("Delayed got %O\n", await(G->G->DB->query_ro("select 1234")));
}

//Should this be triggered automatically upon API failures? If so, move it back into poll.pike.
@"Validate one user's credentials, or all users, or --bot for bot channels":
__async__ void validate_user_credentials() {
	string tables = "stillebot.config", where = "";
	array ids = G->G->args[Arg.REST];
	if (sizeof(ids)) {
		where = " and twitchid = any(:ids)";
		array names = filter(ids) {return !(int)__ARGS__[0];};
		if (sizeof(names)) {
			array users = await(get_users_info(names, "login"));
			mapping lookup = mkmapping(users->login, users->id);
			ids = map(ids, lambda(string n) {
				if ((int)n) return n;
				if (string id = lookup[lower_case(n)]) return id;
				error("Unknown user name %O\n", n); //Should normally happen at an earlier step
			});
		}
	}
	//"pike stillebot --exec=validate_user_credentials --oldonly" to check those that are at least a year old.
	//"pike stillebot --exec=validate_user_credentials 49497888" to just check one or more userids.
	if (G->G->args->oldonly) where += " and (data->>'validated')::int < extract(epoch from now() - interval '1 year')::int";
	if (G->G->args->bot) tables += " join stillebot.botservice using (twitchid)";
	array creds = await(G->G->DB->query_ro("select twitchid, data from " + tables + " where keyword = 'credentials' "
		+ where + " order by twitchid", (["ids": ids])));
	foreach (creds; int i; mapping row) {
		mapping cred = row->data;
		werror("[%d/%d] Checking %d %s...\n", i + 1, sizeof(creds), row->twitchid, cred->login || "(unknown)");
		mixed resp = await(twitch_api_request("https://id.twitch.tv/oauth2/validate",
			(["Authorization": "Bearer " + cred->token])));
		//If the authentication has been completely revoked, we no longer have a valid token.
		//This is signalled by status 401 "Unauthorized", which notably is NOT sent as an
		//HTTP status code, and so we do not receive an exception.
		if (resp->status == 401) {
			werror("Credentials no longer valid, deleting.\n");
			await(G->G->DB->delete_user_credentials(row->twitchid));
			continue;
		}
		array scopes = sort(resp->scopes || ({ }));
		if (cred->scopes * " " != scopes * " ") {
			werror("Scopes have changed! Gained %O\nLost %O\n", scopes - cred->scopes, cred->scopes - scopes);
			cred->scopes = scopes;
			cred->validated = 0; //Force an update
		}
		if (cred->validated < time() - 604800) { //Save back to the database only if it was >1 week old, or of course if the scopes have changed.
			if (cred->validated) werror("Credentials are >%d days old, saving\n", (time() - cred->validated) / 86400);
			cred->validated = time();
			await(G->G->DB->save_user_credentials(cred));
		}
	}
}

__async__ void emotify() {
	//TODO: Get this from stdin or a file passed as an arg
	string content = #"* Devi cleans her glasses kaypikeEYES1
* Ironmania snipes the streamboss rosuavSnipe
* Cat Tax unlocked devicatAww
* We get raided by someone awesome twitchRaid
* Puzzle completed 🧩
* Two people in chat with the same nickname devicatWut
* CandiCat is sassy devicatCandiCat
* Raptor sighting scudDance
* Devi is addressed by a long nickname devicatDab
* Chii takes over the stream devicatCHII
* Discussion of mental health devicatPop
* Fourth Wall community gift devicatGift
* Weird out-of-context quote ImTyping
* Hype Train! devicatHypeTrain1
* Evil Laughing Song plays maayaEvil
* Reverse sub-only mode SUBprise
* 500+ plushies have a party devicatCozy
* Devi talks colour theory maaya25k
* Euphonium makes a bad (good?) pun rosuavBadumTish
* Wenffyria wins a colouring book page devicatGG
* Devi's fastest at renaming someone HypeFirst
* Really long stream streak HypeTrophy
* Preview of a Devi WIP maayaHands
* The crown is seized devicatCrown
* PotatoIsFired promotes Devi devicatLvlup";
	//Gather some sources of emote IDs
	mapping emotes = (["devicatCHII": "1293024",
		"devicatGift": "emotesv2_a3184def9f734983879da244b833ade9",
		"ImTyping": "emotesv2_b0c6ccb3b12b4f99a9cc83af365a09f1",
		"devicatCandiCat": "emotesv2_e5f5086f71454abeb8c6aa331a8b3ed6",
		"rosuavBadumTish": "emotesv2_e31c8f16e34442d4a891876f93207c18"]);
	emotes |= await(G->G->DB->load_config(49497888, "bot_emotes"));
	emotes |= Standards.JSON.decode(Stdio.read_file("../devicatoutlet.github.io/_quotes.json"))->emotes;
	foreach (content / "\n", string line) {
		array words = (line - "* ") / " ";
		string emoteid = emotes[words[-1]];
		if (emoteid) write("<td>%s<br><img src=\"https://static-cdn.jtvnw.net/emoticons/v1/%s/1.0\" title=\"%s\"></td>\n",
			words[..<1] * " ", emoteid, words[-1]);
		else write("<td>%s</td>\n",
			words * " ");
	}
}

__async__ void channel_scopes() {
	//Audit channel permission scopes; we need all active channels to have granted these.
	//Scope list copied from modules/http/activate.pike
	add_constant("connect_to_channel", __async__ lambda(int uid) { });
	array wantscopes = channel_scopes_required / " ";
	array channels = await(G->G->DB->query_ro(#"
		select stillebot.botservice.twitchid as userid, login, display_name, coalesce(data, '{}') as creds
		from stillebot.botservice left join stillebot.config
		on stillebot.botservice.twitchid = stillebot.config.twitchid and keyword = 'credentials'
		where deactivated is null order by userid"));
	foreach (channels, mapping chan) {
		array havescopes = chan->creds->scopes || ({ });
		array needscopes = wantscopes - havescopes;
		if (sizeof(needscopes) && (chan->creds->missing||({})) * " " != needscopes * " ") {
			werror("%O needs %O\n", chan->login, needscopes * " ");
			chan->creds->missing = needscopes;
			await(G->G->DB->save_config(chan->userid, "credentials", chan->creds));
		}
	}
}

__async__ void voice_scopes() {
	//Check what permissions we have for channel voices
	mapping voices = await(G->G->DB->load_all_configs("voices"));
	multiset seen = (<>);
	foreach (voices; string|int channel; mapping vox) {
		foreach (values(vox), mapping voice) {
			if (seen[voice->id]) continue; seen[voice->id] = 1;
			mapping creds = G->G->user_credentials[(int)voice->id];
			string mode = "Unknown";
			array scopes = creds->?scopes || ({ });
			if (has_value(scopes, "user:write:chat")) mode = "EventSub/API";
			else if (has_value(scopes, "chat_login")) mode = "IRC";
			write("%d: %s: %s\n", channel, creds->?user_info->?display_name || creds->?login || voice->name, mode);
		}
	}
}

__async__ void clean_notif_perms() {
	//TODO: Also check the currently-available scopes, and remove any notif perms now granted
	//TODO: Check with each module to see if it still wants this need (eg if a command is gone,
	//it won't need to trigger this). Currently hard-coded.
	foreach (await(G->G->DB->load_all_configs("userprefs")); int twitchid; mapping prefs) {
		if (!prefs->notif_perms) continue;
		int changed = 0;
		foreach (indices(prefs->notif_perms), string perm) {
			array needs = prefs->notif_perms[perm];
			foreach (needs; int i; mapping need)
				if (need->reason == "activation") {needs[i] = 0; changed = 1;}
			needs -= ({0});
			if (!sizeof(needs)) {m_delete(prefs->notif_perms, perm); changed = 1;}
			else prefs->notif_perms[perm] = needs;
		}
		if (changed) await(G->G->DB->save_config(twitchid, "userprefs", prefs));
	}
}

__async__ void session_jsonify() {
	foreach (await(G->G->DB->query_ro("select cookie, data, active from stillebot.http_sessions")), mapping row) {
		mapping data = decode_value(row->data);
		if (sizeof(data) == 1 && data->cookie == row->cookie) {
			//Degenerate session
			werror("Degenerate [%O]\n", row->active);
			await(G->G->DB->save_session(data));
			continue;
		}
		if (catch (Standards.JSON.encode(data))) werror("Not JSON compatible:%{ %s%}\n", sort(indices(data)));
		else werror("OK:%{ %s%}\n", sort(indices(data)));
		if (m_delete(data, "scopes")) await(G->G->DB->save_session(data));
	}
}

__async__ void create_fanclub() {
	if (sizeof(G->G->args[Arg.REST]) != 3) {werror("Pass keyword, owner, and title to create a new fan club.\n"); return;}
	[string kwd, string ownername, string title] = G->G->args[Arg.REST];
	mapping owner = await(get_user_info(ownername, "login"));
	if (!owner) {werror("Owner not found (provide Twitch user name)\n"); return;}
	await(G->G->DB->mutate_config(0, "fanclubs") {
		mapping clubs = __ARGS__[0];
		if (clubs[kwd]) {werror("Club already exists: %O\n", clubs[kwd]); return;}
		clubs[kwd] = ([
			"title": title,
			"owner": owner->id,
			"members": ([]),
		]);
	});
}

__async__ void test() {
	//Recode this to whatever's needed, and use "pike stillebot --test" to run it.
	werror("Nothing to see here, move along.\n");
	//If you need something from a specific module:
	add_constant("hook_allmsgs", "ignore"); //Suppress annotations if needed.
	object chan_hyperlinks = G->bootstrap("modules/http/chan_hyperlinks.pike");
	//Need preloaded configs?
	await(G->G->DB->preload_configs(({"variables", "voices"})));
	//Need a channel object? Try this:
	object connection = G->bootstrap("connection.pike");
	object channel = connection->channel((["twitchid": 0, "login": "!demo", "display_name": "Demo", "data": ([])]), ({ }));
	/* Example:
	werror("Text: %O\n", channel->expand_variables("Leader 1 is {leader.1.username}.", ([
		"{leader}": ({(["username": "foo"])}),
	]), ([]), ([]))); // */
	/* To execute commands:
	await(channel->_send_with_catch((["user": "demo", "displayname": "Demo", "uid": "0"]),
		(["mode": "wrap", "message": ({"This is a", "wrapped message."}), "prefix": "/me "]),
		([
			"{var}": "some value",
		]), (["simulate": lambda(string m) {werror("--> %s\n", m);}]))); // */

	mapping cfg = await(G->G->DB->load_config(0, "tiltify"));
	mapping tf = await(G->G->DB->load_config(473758739, "tiltify"));
	string id = "7d8a11d6-b9d5-4384-bbc7-6bd0a49efc76";
	mapping auth = Standards.JSON.decode_utf8(await(Protocols.HTTP.Promise.post_url(
		"https://v5api.tiltify.com/oauth/token",
		Protocols.HTTP.Promise.Arguments((["headers": ([
			"Content-Type": "application/json",
		]), "data": Standards.JSON.encode(([
			"grant_type": "client_credentials",
			"client_id": cfg->clientid,
			"client_secret": cfg->clientsecret,
			"scope": "webhooks:write",
		]))]))
	))->get());
	object res = await(Protocols.HTTP.Promise.put_url(
		"https://v5api.tiltify.com/api/private/webhook_endpoints/" + cfg->endpointid + "/webhook_subscriptions/" + id,
		Protocols.HTTP.Promise.Arguments((["headers": ([
			"Content-Type": "application/json",
			"Authorization": "Bearer " + auth->access_token,
		]), "data": Standards.JSON.encode(([
			"event_types": ({"public:direct:donation_updated", "public:direct:fact_updated"}),
		]))]))
	));
	mapping ret = Standards.JSON.decode_utf8(res->get());
	werror("%O\n", res->headers);
	werror("RESULT %O\n", ret);
}

protected void create(string name) {
	::create(name);
	G->G->utils = this;
}
