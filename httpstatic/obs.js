import {choc, set_content, DOM, on} from "https://rosuav.github.io/choc/factory.js";
const {} = choc; //autoimport

export function render(data) {
	if (data.version && data.version !== code_version) location.reload();
}

export function sockmsg_get_status(msg) {
	obsstudio.getStatus(status => ws_sync.send({cmd: "response", key: msg.key, ...status}));
}
export function sockmsg_get_scene(msg) {
	obsstudio.getCurrentScene(scene => {
		if (scene) ws_sync.send({cmd: "response", key: msg.key, scenename: scene.name})
		else ws_sync.send({cmd: "response", key: msg.key, error: "insufficient permissions"})
	});
}
export function sockmsg_set_scene(msg) {
	obsstudio.setCurrentScene(msg.scenename);
	sockmsg_get_scene(msg);
}

//TODO maybe: Allow the broadcaster to request additional events (eg start/stop recording)
//which we can then push through the same way.
function obsevent(e) {ws_sync.send({cmd: "event", type: e.type, detail: e.detail});}
window.addEventListener("obsSceneChanged", obsevent);
//TODO maybe: saveReplayBuffer?

//ws_sync.send({cmd: "logme", keys: Object.keys(obsstudio).sort()});
//obsstudio.getControlLevel(sc => ws_sync.send({cmd: "logme", sc}));
