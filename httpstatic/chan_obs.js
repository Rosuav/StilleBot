import {choc, set_content, DOM, on} from "https://rosuav.github.io/choc/factory.js";
const {} = choc; //autoimport
import {simpleconfirm} from "$$static||utils.js$$";
import {cmd_configure, publish_command, get_command_basis} from "$$static||command_editor.js$$";

const provisions = {
	obsSceneChanged: {"{name}": "Name of newly-selected scene"},
};

cmd_configure({
	subscribe: "-",
	get_command_basis: cmd => {
		set_content("#advanced_view h3", ["Edit actions for " + cmd.id]);
		return {
			type: "anchor_special",
			_provides: {
				"{username}": "The broadcaster", "{uid}": "ID of that person",
				"{event}": "Name of the event: " + cmd.id,
				...provisions[cmd.id],
			},
			_desc: "Happens when OBS tells us something changed",
			_shortdesc: "an OBS event happens",
		};
	},
	save_command: (cmdname, original, response, language) => {
		ws_sync.send({cmd: "set_action", event: cmdname, response, language});
	},
});

export function render(data) {
	if (data.nonce) DOM("#obslink").href = "obs?key=" + data.nonce;
	//NOTE: After an event is edited, it will be pushed out as a single entry in
	//events[] even if there are other events. Do not overwrite them.
	if (data.events) for (let e in data.events)
		publish_command(e, data.events[e]);
}

on("click", "#resetkey", simpleconfirm("Revoking the key will replace it with a new key, disabling the old one. Do it?", e =>
	ws_sync.send({cmd: "resetkey"})
));
