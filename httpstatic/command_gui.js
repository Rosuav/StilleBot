/* Graphical command editor

Originally developed outside of StilleBot as https://github.com/Rosuav/CanvasTest - for
early file history, check that repository.

*/
/* TODO
Allow a flag to be removed. Currently, you have to drag a replacement flag, but it should make sense
to say "no I don't want this to be mod-only any more". Or alternatively, always show the default flag??

Label can be a single string, an array of strings, or an array of labels, where each label can be
a string or an array of parts. Thus you can turn a single string into [["piece one", " ", "piece two"]]
to make it a set of parts. Parts can be images {icon: "https://..."} or text.

Note that some legacy forms are not supported and will not be. If you have an old command in such a
form, edit and save it in the default or raw UIs, then open this one.

Some particularly hairy types of operations are not available in tools, but can be imported, and
are then able to be saved into favs. Maybe I'll eventually make a separate tray for them??

An "Element" is anything that can be interacted with. An "Active" is something that can be saved,
and is everything that isn't in the Favs/Trays/Specials.
  - The primary anchor point may belong in Actives or may belong in Specials. Uncertain.
*/
import {set_content, choc, replace_content, lindt, DOM, on, fix_dialogs} from "https://rosuav.github.io/choc/factory.js";
const {A, BR, BUTTON, CODE, DETAILS, DIALOG, DIV, FORM, H3, H5, HEADER, IMG, INPUT, LABEL, LI, OPTGROUP, OPTION, P, SECTION, SELECT, SUMMARY, TABLE, TD, TEXTAREA, TR, U, UL} = choc; //autoimport

const SNAP_RANGE = 100; //Distance-squared to permit snapping (eg 25 = 5px radius)
const canvas = DOM("#command_gui");
const ctx = canvas.getContext('2d');
const FAV_BUTTON_TEXT = ["Fav ☆", "Fav ★"];
const voices_available = {"": "Channel default"}, voiceids = [""]; //Note that this will show up after the numeric entries, even though it's entered first
const rewards = {"": ""}, reward_ids = [""]; //Mutated when collections get updated
let alertcfg = {stdalerts: [], personals: [], loading: true};
fetch("alertbox?summary", {credentials: "include"}).then(r => r.json()).then(c => alertcfg = c);
const emotes_available = { };

//See rebuild_spritesheet for how this is generated. Whenever it needs updating, call that,
//commit the change.
const spritesheet = {"🔒":1,"🗡️":19,"💎":37,"👪":55,"🌞":73,"🌚":91,"":"data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAABAAAABtCAYAAACoT+F+AAALxUlEQVR4AexYaXRV1RXe5w7vvfsmEhIaCAkhISRggGCxKoOAWFGXjAKygB8KzrWgBNBiEVPDYlBsbVlSrBaU1qJVQRkWooAQQYjEQpBQDGNDnpnzkrz53eF07ysvZiDRZVfXal3edb6zz97n298599z77j33CfAfHlcVeH7PkQV/PV7W+OK+4kjBtgNlK947NLOzcToIrNhWeH1i925rK6vrjvr9gQIO7AJwY/2z2w/lXE2kgwAAf8hTUVO65PYRty+bPGaFVRBnABiNzDAe+k4CnPFEg8HFGPnJyaN8BsB5YEaPWKy17TADDsDiharU5sOZf/J9mv1B86H+G9xifRJwxuAqRxsB78F+pQNdJyemOj3XORLiH7B3d9/mSIx7qKe9asggd/FM7/6Mw+012ggEa7zu8dLvYbxrI0R8wRZM6rYebmYvgb+uMa5LAT1qGE2eeqg76+mA5soG4KqhdynQuvPsZQmWbkiGy9Vi63CHdptTaN1rt+kQijBwKFrrcId2pwJ1TTLEuSLQ0Cx3SGodaCPAgZfFOnMzo5A/rw4yU76ZAd4jLf0xXhuBtDlNt0qg92DApwOHua0whXPePW120/RYYsy2EaBg8mxfXerspnf7zGl8rRXeR3Ev9bdHB4H2hG/z/w8Fthcoq9/Jh+tip9blKbzyhJISI5J9ZHjWlC+O9Z3p8zn2k0/oUiArSdy+KU+5kYgLRg74bUq8Y5vPLyY0euUFFCN0KaAx/8S0XvJbq2b95J0Ep2VhMKJBY1CbtHBj42uUTOhSIH5WZVTJfVT5V88p08SkxkpfKPrkhqNnDlBiDJ0KFDc0dIuq/GA07d7ynAwOPXtFpNwR5Z/EEmO2gwDesuNKa2qcmj+8L6rp4QOnKnO8vedslIXqgcDZg5sWWQbEksmaAphkRYyjwKVL8Kk/on6kahoUnrg4kAHb8PTUMXn3rIL6+14IzhWYbCFeDKYAYyyC2I8iSdXiVzuiqmE/WHJpoM6NlcunjVmI5P7Yp6CFe9YGTpKNwRQgBwlJn1VUblB13qPw5Pl+OhiLn5k2toD6ULwYEaJ2e7QIFFVUPq/pemZhyYUMEcRfLJ8yZiORUXgZ2c4gUAcmz9ANY+iBkospmmHc96spN23GESPUh3YF2c5gCoQi6qyDJy6E8ZwnLZ86ZheOmttZQvu4KfD5+YqXnpo8+vrlU8Z+giMGESXtiZ35psCi8SP2dUb4trgp8G2krvp/aAK7KnjWdo/21g6PZiB4DBjTd3ylvba7kvdtvx4ta1Ae4JMNpu9lAHcjCQ3WVwo6AnC4J6iqH8KqE+OvhE1jClRwnsA5/3OmWwhgtBnRoXAO9Qt3XZBRbCPklzpjBFMgFDBePN2sf7nLozXvPacdKzyrni316EcNgO3JNjjazymcUyThxF3DUiuHpSWUy3Yjv43Aso+DUmEVHxTQ4HqrjSV4A7w/l3QdLMEJsmwoDgkyz/i0tHi7PHzq0J6ZL0zu724jcLgksviNPbU1Ow83FkaBu10KL81JUa/F6QqXwuHkgG4Uo7iY5WKHBneDmnSX9ak2AhXLEj2qCDOrG9ShWz+uz8hNgIs5irMsx+Y4kaM4PAFNrMlxC+lOiQ1gTJo+MZnVtREgp/KJ3v9AOw1wJ/T+F8F0SWBDryC3STWG4iKGOBcnYvIZ5LUUcxFjXvnS3nuBwQOfV0RzgurXmw3N4CeDGu/JBJgzKYUdjXFjto0ABcufTHkdr/lvPjgTrCK/NsqDAmOLJiZL28hvjw4CRMCZ5L95PHhK51BRH+FHJiSLL1L8ariqABGLHkl6tMijPXtnsryI/M7QqQAlzMq2vEK2K3Qp0FVirO9HAYD/2hqk4iqLCCr0Ok+mxtUQmwGRerUi7MH2XQgqD2O1FRErfbDBEGaJCcxCbx2CymysPIifIyTEcIQPcRuCyg6sRiLMQgKkOAE9O2IugnYqlJyB7dWIJMQgBD1sH0dbg5iHMJ+LJPAYOrR5uBYtJb6HlsrHWGUhTiFsiCOIaxDECaN9AGFeheexMQrRHbEXsRMRRHDEJMQwBH2tFaE9jqCShtXLCFMggg1aQFpIcx+EPq0BGqA1oC9W+lZIx8DbiEsIWmQaBAR0qPNVtAcR6xFUDKoQ9L2zHS1trMjSrOjdQRbDYM6AGmexOoaIlcPYoJHQwDmsYn1RbNNj7TJas9AiUuMPWC1BxMp92NiCoLIBq1gfXc770Y8tdMsMMPb9SmwG3y8bs34U+OY+wOX4pvDj2XP40ZQhFCGrHR9Il47cDjAXEV+cjBcNSOClGX14CTgg1HwnV6Pr+ZGeY7kWXS8EvVP5HnDwkswUk8fxDXpFyhTANgOLNtjwRZ8xmhOXcBCHcKt9pGFxbeayfSRn0gBDSVxkBIPPgKANNvlYURGoYgwMaPIGmKb+FCzOp7jdNQCs+HgQpVSw4u/L7kwDm+PXTNeGQwB5xKdEhMAPZbt4ccYoENhYEGQZREmGSEAEXwNo1fg7a2oACPrw+cgsIIgSMD5GRX4t5mE+CCD7LbhDW2wAPM0NPdtbFYRNb9kBP/LAf06FxmofvLzFBfUe/BFqaj9g7GmRG4sTMQ/wENgNnnrWUDVf0PVCFglLVr8XsuPrwSaqIFk0MJpFGJjYADY/7v5CQQnU6CHWUD2f8jAfBJ6Ps7A5E8FQ7TwaAhtE4Wd9G4DhlCJ+ESTGYXg/FJRUwGTghqEA8s08VBDgjt7xht2ZB0zMEkAPiy4GQYsMZ75yQpNTgwt+KwQkC0huAZgAERDEbLDb8ygP82n0hLAgwzoD2HN4fmWMAcRhYneXCrVNVkhwRyEe2xQHUbiAdg3IwjqwJYRNAZZ7MsCGXvxMl8UibrUzHCGKJC0tKQTDr/ECWfR1jEe4rAggK0XEpzzAQ0AA/zuIsiPexhXXhyCLvwRJLuECXTl2zrSypYziTHG9pzlxG8oBOykT8BTQsrtBB9FXLBh8JfQMvm64uv8THO6PANQJYHd/CM64sxjf3KQJayTBdwwY3niYR8WcATVYbnWAjahoYDkQ5c74rcxlncvugC+Z2zoPXPFbKB53U7nX5OFulHIILQLkxCANPrWNDa0w3w1k2aDSN2N97e1VBdqTuvL/xwQy58+3jlu0Nm3cwlVTb81bs/K2Jc/9kewtj6+ZPnpxQfrYe/Nt0O5oOYVhD67uli4m3yUzvtlmtW2xKfalVpv9YZuioJXfsHHr38R4y0zitdYwBYY9mG932/SZ+DhYabHaRmOy1eZwgIIga7M7MGy7URLlAuIRPyZCAswlwhBRFPNk2dLXYrOB1aaA1WoDiwVhVcCCPkG2WFJFUcgjPgowBAh43hYmCTNEUcqSLDJIoggMuwRRhEg4jG0GoiAAfjPg88ECAvI48jPvmG8BPISkgGLhwCaKksi4GoHq08VwauurEKj1QG1lBahBH5w/uAPO798K0WYviKLI8BExMamX8rVAWGICcJ4BOKrN4YT0IcOg1zXX4o/OBZIkQVQzoM+w0dCrXza4urmBCUgEyDDzaAYIMDjXDfxMBEMHh8sJWTeMAtnuQAEZwjgDd0IiZF43HKyKghT8fwcfnpRHEFySogM3yjRVg2A4CjVeP1RX1UKgoQa0sB9skgiN9XVQVe+DxuYgaFF8tBlGmYvyUEGoqQXatuzUNdVQI2EIh0IQQbGmynII1Hig/vIFUDUdQqEwRLCfeMDZzit5IJx+O18VBPYugHE6ioRICEcxODh69wNnSibYe6WDjn44FADqB8ZPCxJ7l/JwAkD3AVdY9y8sdmuBJIlniBTy+yHk9wG+LwBHhCC2aXayJJ5X7PYC4mMyR5gCsHvdgkhz1LLD4bQviIt377bbLSHgBhi4qGQVxRaJ7x6339nN+Zg3Ku4gPiUTaAZk4cjv8kLbhMZ9zqA6o0dCws1pqcmL0/okryabmBB3i8jEyUN4w27imQlXqhYB08/PN/6ydklg05J5Ra/m3fvCxry5S8m+/sT9h9/Of9Sfj/0mr1XVVqBVx3dt/gAE/g0AAP///uRwQwAAAAZJREFUAwCmdsYXkG3MWgAAAABJRU5ErkJggg=="};

document.body.appendChild(DIALOG({id: "properties"}, SECTION([
	HEADER([H3("Properties"), DIV([BUTTON({type: "button", className: "dialog_cancel"}, "x"), BR(), BUTTON({type: "button", id: "toggle_favourite"}, "fav")])]),
	DIV(FORM({id: "setprops", method: "dialog"}, [
		TABLE({id: "params"}), P({id: "typedesc"}),
		UL({id: "providesdesc"}), DETAILS({id: "moreprovides"}, [SUMMARY("- more -"), UL({id: "moreprovidesdesc"})]),
		P({id: "templateinfo"}, [
			"This is a template and cannot be edited directly. Drag it to create something in the", BR(),
			"command, or ==> ", BUTTON({id: "clonetemplate", type: "button"}, "Add to command")
		]),
		P(BUTTON({id: "saveprops", accesskey: "a"}, "Close")), //The access key makes sense when it changes to Apply
	])),
])));
document.body.appendChild(DIALOG({id: "emotepicker"}, SECTION([
	HEADER([H3("Emotes for <USER>"), DIV([BUTTON({type: "button", class: "dialog_cancel"}, "x")])]),
	DIV({id: "emotelist"}, [
		"loading...",
	]),
	P([BUTTON({class: "dialog_close"}, "Close"), " Tip: Hold Ctrl to insert multiple without closing picker"]),
])));
fix_dialogs();

//Perform one-time initialization of the display context. It's not strictly one-time though,
//as this seems to get reset when the canvas is resized.
function initctx(ctx) {
	ctx.font = "12px 'Lexend', 'Noto Color Emoji', 'Noto Sans Symbols 2', sans-serif"; //Match the font names with the ones used in stillebot.css
}
initctx(ctx);

const in_rect = (x, y, rect) => x >= rect.left && x <= rect.right && y >= rect.top && y <= rect.bottom;
const arrayify = x => Array.isArray(x) ? x : [x];
const ensure_blank = arr => {
	if (arr[arr.length - 1] !== "") arr.push(""); //Ensure the usual empty
	return arr;
};

function automation_to_string(val) {
	//NOTE: Keep this in sync with the same-named function in cmdmgr.pike
	if (!val) return "";
	if (!Array.isArray(val)) {
		//Parse string to array, then parse array to string, thus ensuring canonicalization.
		const mode = val.includes(":");
		const m = val.split(mode ? ":" : "-");
		if (m.length === 1) m.push(m[0]);
		val = [m[0]|0, m[1]|0, mode];
	}
	const [m1, m2, mode] = val;
	if (mode) return ("0" + m1).slice(-2) + ":" + ("0" + m2).slice(-2); //hr:min
	else if (m1 >= m2) return ""+m1; //min-min is the same as just min
	else return m1 + "-" + m2; //min-max
}

//Return null if there aren't any, or an object mapping "{someplaceholder}" to a description of it.
function provides(el, type_override, params, provisions) {
	let prov = types[type_override || el.type].provides || el.provides;
	if (typeof prov === "function") return prov(el, provisions || { });
	if (Array.isArray(prov)) {
		//Ignoring any null entries in the array (which represent non-selecting params),
		//find a mapping of parameter values to additional provisions.
		const ret = { };
		let idx = 0; //Step through the params sequentially
		let nextprov;
		while (prov) {
			for (let i = 0; i < prov.length; ++i) {
				if (!prov[i]) {++idx; continue;}
				const next = prov[i][params[idx++]] || { };
				Object.assign(ret, next); delete ret[""];
				nextprov = next[""];
				break; //There shouldn't be anything after a non-null entry anyway
			}
			prov = nextprov; nextprov = null;
		}
		return ret;
	}
	return prov;
}
//For display of the provision itself, show this. If the label begins with "*", it's less-recommended and can be buried behind a twistie.
function provision_label(prov) {
	if (typeof prov === "string") return prov;
	if (Array.isArray(prov)) {
		if (prov.length === 2) return prov[0];
		const lbl = provision_label(prov[0]);
		if (lbl[0] === "*") return "*Collection of " + lbl.slice(1); //Carry the depreferred marker through
		return "Collection of " + lbl;
	}
	//Else it's a record. If it's depreferred, this MUST be marked using the ["\0"] notation.
	return prov["\0"] || "Record of " + Object.keys(prov).join(", ");
}
//For downstream examination of the value provided, show this.
function provision_type(prov) {
	if (Array.isArray(prov) && prov.length === 2) return prov[1];
	//All other forms are giving the type without any separate label.
	//(A string alone functions as both type and label.)
	return prov;
}

const default_handlers = {
	//Validation sees the original value and determines whether it's possible for it to be correct.
	validate: val => typeof val === "string" || typeof val === "undefined",
	//Normalization takes the original value and returns a canonical representation of it. The
	//unnormalized version has to have passed validation, but every other part of the code can
	//assume that the data will have been normalized. Note that this should be idempotent, and
	//will be called also on saving.
	//normalize: val => val,
	//Create the appropriate DOM element for this (called a "control" because the word "element"
	//has so many different meanings here).
	make_control: (id, val, el) => INPUT({...id, value: val || "", size: 50}),
	//Fetch the serializable value from the DOM element. Inverse of make_control, to an extent.
	//retrieve_value: (val, el) => val.value,
	//Override the way that subsequent-parameter governing is done
	//get_governor: val => val,
	//Provide a list of tab completion options
	//tab_complete: () => [],
};
const required = {...default_handlers, validate: val => typeof val === "string"}; //Filter that demands that an attribute be present
const numeric = {...default_handlers, //Anything that absolutely must be a number
	validate: val => typeof val === "number",
	make_control: (id, val, el) => INPUT({...id, value: val || "", size: 5, type: "number"}),
	retrieve_value: el => +el.value,
};
const number = {...default_handlers, //Something that's conceptually a number but has variables substituted on the back end
	validate: val => typeof val === "number" || typeof val === "string",
	make_control: (id, val, el) => {
		//If it looks like a number, provide a numeric control, but allow overriding to string.
		if (!val || typeof val === "number" || val === "" + +val) return [
			INPUT({...id, value: val || "", size: 5, type: "number"}),
			BUTTON({
				type: "button", class: "numeric_text",
				title: "Switch to advanced mode",
				onclick: e => {DOM("#" + id.id).type = "text"; e.currentTarget.remove();}
			}, "\u{1F589}"),
		];
		return INPUT({...id, value: val, size: 5, type: "text"});
	},
	//Returns the value unparsed; the value will always be a string.
};
const bool_attr = {...default_handlers,
	make_control: (id, val, el) => INPUT({...id, type: "checkbox", checked: val === "on"}),
	retrieve_value: el => el.checked ? "on" : "",
};
const text_message = {...default_handlers,
	validate: val => typeof val === "string" && val !== "",
	make_control: (id, val, el) => {
		//Collect up a list of parents in order from root to here
		//We scan upwards, inserting parents before us, to ensure proper ordering.
		//This keeps the display tidy (having {param} always first, for instance),
		//but also ensures that wonky situations with vars overwriting each other
		//will behave the way the back end would handle them.
		//Note that, in case one element's provisions depend on its parents, we
		//actually scan both up and down - up to collect all the parents, then down
		//to actually get the variables.
		const parents = [];
		for (let par = el; par; par = par.parent && par.parent[0]) parents.unshift(par);
		const allvars = { };
		for (let el of parents) Object.assign(allvars, provides(el, null, el.builtin_param || [], allvars));
		//Gather the provisions as buttons; those with asterisked labels are depreferred and buried behind a twistie.
		const prov = [], moreprov = [];
		Object.entries(allvars).forEach(([v, d]) => {
			const t = provision_type(d);
			//When the variable is an aggregate value (array/record), fill out the name
			//followed by a dot, rather than closing the brace immediately. Keep the button
			//label the same though. (Or should it say "{stuff...}" for a collection?)
			const insertme = typeof t === "object" ? v.slice(0, -1) + "." : v;
			const lbl = provision_label(d);
			const depreferred = lbl[0] === "*";
			const btn = BUTTON({type: "button", title: lbl.slice(depreferred), class: "insertvar", "data-insertme": insertme}, v);
			(depreferred ? moreprov : prov).push(btn);
		});
		return DIV({className: "msgedit"}, [
			DIV({className: "buttonbox attached"}, prov),
			DETAILS([SUMMARY("- more -"), DIV({className: "buttonbox attached"}, moreprov)]),
			TEXTAREA({...id, "data-editme": 1, ".provided_vars": allvars}, el.message || ""),
			DIV({class: "emotepicker"}, "☺"),
			DIV({class: "slashcommands short"}, slashcommands(el.message || "")),
			DIV({class: "slashcommands full"}, slashcommands(el.message || "")),
		]);
	},
	retrieve_value: (el, msg) => {
		//Assumes that we're editing the "message" attribute
		const txt = el.value;
		if (!txt.includes("\n")) return txt;
		//Convert multiple lines into a group of elements of this type
		const lines = txt.split("\n").filter(l => l !== "");
		if (lines.length <= 1) return lines[0] || ""; //Multiple lines but only one non-blank line, so use it as-is.
		msg.message = lines.map((l,i) => ({type: msg.type, message: l, parent: [msg, "message", i]}));
		msg.type = "group";
		delete msg.actionlink; //Force the "pencil" link to be recalculated - a group is shorter than a message
		actives.push(...msg.message);
		msg.message.push("");
		return msg.message;
	},
};
//Factory function for all forms of duration dropdown eg cooldowns and delays.
//The available selections should be an object mapping values to descriptions;
//a "Custom" entry will automatically be added. Note that the internal IDs all
//refer to "cd" implying the original sole use for this code, cooldowns; there
//are now several other uses so the name is orphanned, but no need to change.
function duration_dropdown(sel) {return (id, val, el) => {
	let num = +val, unit = "1";
	if (num >= 3600 && (num % 3600) === 0) {num /= 3600; unit = "3600";}
	else if (num >= 60 && (num % 60) === 0) {num /= 60; unit = "60";}
	return DIV({".duration_selections": sel}, [
		INPUT({...id, value: val, class: "actualval", type: "hidden"}), //Hidden input to store the actual value
		SELECT({name: "cdlength_selector", value: sel[val] ? ""+val : "*"}, [
			Object.entries(sel).map(([value, label]) =>
				OPTION({value}, label)
			),
			OPTION({value: "*"}, "Custom..."),
		]),
		//These are visible only if Custom is selected, but always present
		INPUT({name: "cdlength_number", value: num, size: 5, type: "number"}),
		SELECT({name: "cdlength_unit", value: unit}, [
			OPTION({value: 1}, "seconds"),
			OPTION({value: 60}, "minutes"),
			OPTION({value: 3600}, "hours"),
		]),
	]);
}}
const cooldown_length = {...default_handlers,
	validate: val => +val === -1 || +val > 0,
	make_control: duration_dropdown({
		"-1": "Till stream reset",
		1: "1 second",
		30: "30 seconds",
		60: "1 minute",
		900: "15 minutes",
		3600: "1 hour",
		86400: "1 day",
	}),
	retrieve_value: el => +el.value,
};
function set_cdlength(parent, val) {
	let num = +val, unit = "1";
	if (num >= 3600 && (num % 3600) === 0) {num /= 3600; unit = "3600";}
	else if (num >= 60 && (num % 60) === 0) {num /= 60; unit = "60";}
	parent.querySelector(".actualval").value = val;
	parent.querySelector("[name=cdlength_selector]").value = parent.duration_selections[val] ? ""+val : "*";
	parent.querySelector("[name=cdlength_number]").value = num;
	parent.querySelector("[name=cdlength_unit]").value = unit;
}
on("change", "[name=cdlength_selector]", e => e.match.value !== "*" && set_cdlength(e.match.parentElement, e.match.value));
on("change", "[name=cdlength_number],[name=cdlength_unit]", e => {
	const par = e.match.parentElement;
	const num = +par.querySelector("[name=cdlength_number]").value;
	const unit = +par.querySelector("[name=cdlength_unit]").value;
	set_cdlength(par, num * unit);
});

//Special case: The cooldown name field can contain an internal ID, eg ".fuse:1", which won't be interesting to the user.
const cooldown_name = {...default_handlers,
	normalize: val => {
		if (val && val[0] === '.') return "";
		if (val && val[0] === '*' && val[1] === '.') return "*";
		return val;
	},
	make_control: (id, val, el) => {
		if (!val) val = "";
		const per_user = val[0] === "*";
		if (per_user) val = val.slice(1);
		return [
			INPUT({...id, value: val, size: 50}),
			LABEL([
				INPUT({...id, name: id.name + "-per-user", id: null, type: "checkbox", checked: per_user}),
				"Per user",
			]),
		];
	},
	retrieve_value: (val, el) => (val.nextElementSibling.querySelector("[type=checkbox]").checked ? "*" : "") + val.value,
};

function monitor_label(m) {
	switch (m.type) {
		case "goalbar": return "Goal bar - " + (m.label || /:(.*)$/.exec(m.text)[1]);
		case "countdown": return "Countdown - " + (m.label || /:(.*)$/.exec(m.text)[1]);
		case "pile": return "Pile of Pics - " + (m.label || m.varname); //No good inherent distinguishing features here
		default: return m.label || m.text //Simple text can be displayed as-is
	}
}

//Special case: Builtins can require custom code.
const builtin_validators = {
	alertbox_id: {...default_handlers,
		make_control: (id, val, el) => SELECT(id, [
			OPTGROUP({label: "Personal alerts"}, [
				alertcfg.personals.map(a => OPTION({".selected": a.id === val, value: a.id}, a.label)),
				!alertcfg.personals.length && OPTION({disabled: true}, alertcfg.loading ? "loading..." : "None"),
			]),
			OPTGROUP({label: "Standard alerts"}, [
				alertcfg.stdalerts.map(a => OPTION({".selected": a.id === val, value: a.id}, a.label)),
				!alertcfg.stdalerts.length && OPTION({disabled: true}, alertcfg.loading ? "loading..." : "None???"), //Should never get "None" here once it's loaded
			]),
		]),
		//NOTE: Will permit anything while loading, but that should only happen if we get a hash link
		//directly to open a command, or if the internet connection is very slow. Either way, the
		//drop-down should be correctly populated by the time someone actually clicks on something.
		validate: val => alertcfg.loading || alertcfg.stdalerts.find(a => a.id === val) || alertcfg.personals.find(a => a.id === val),
	},
	monitor_id: {...default_handlers,
		label: "Monitor",
		make_control(id, val, el) {
			if (!window.cmdedit_collections.monitors[val]) val = Object.keys(window.cmdedit_collections.monitors)[0]; //Select the first if nothing else selected
			return SELECT(id, [
				//TODO: Sort these in some useful way (or at least consistent)
				Object.entries(window.cmdedit_collections.monitors).map(([id, m]) =>
					OPTION({".selected": id === val, value: id, "data-selector": m.type}, monitor_label(m))),
			])
		},
		//NOTE: Will permit anything while loading, but that should only happen if we get a hash link
		//directly to open a command, or if the internet connection is very slow. Either way, the
		//drop-down should be correctly populated by the time someone actually clicks on something.
		validate: val => window.cmdedit_collections.monitors[val],
		get_governor: val => window.cmdedit_collections.monitors[val]?.type,
		tab_complete: () => Object.entries(window.cmdedit_collections.monitors).map(([id, m]) =>
			({value: id, score: 2000, meta: "Monitor", caption: monitor_label(m), skipFilter: true})),
	},
	reward_id: {...default_handlers,
		make_control: (id, val, el) => SELECT(id, [
			reward_ids.map(id => {
				return OPTION({".selected": id === val, value: id}, rewards[id]);
			}),
			OPTION({".selected": val === "{rewardid}", value: "{rewardid}"}, "<Triggering reward>"),
		]),
		//NOTE: Will permit anything while loading, but that should only happen if we get a hash link
		//directly to open a command, or if the internet connection is very slow. Either way, the
		//drop-down should be correctly populated by the time someone actually clicks on something.
		validate: val => val === "{rewardid}" || rewards[val],
	},
	pin_duration: {...default_handlers,
		make_control: duration_dropdown({
			"60": "One minute",
			"300": "Five minutes",
			"1800": "Half hour",
			"stream": "Till end of stream",
			"unpin": "Unpin immediately",
		}),
	},
};

function build_element(param, cfg) {
	if (param.label === null) return null; //Note that a label of undefined is probably a bug and should be visible.
	if (!param.attr) return TR(TD({colspan: 2}, param.label)); //Descriptive text
	let control, id = {name: "value-" + param.attr, id: "value-" + param.attr, disabled: propedit.template};
	const values = param.values || default_handlers;
	if (typeof values === "string" && param.attr === "builtin") {
		//For builtins, allow a drop-down to completely change mode.
		//NOTE: This does NOT claim focus; the first "real" attribute
		//should be the one to get focus.
		return TR([TD(LABEL({htmlFor: "value-" + param.attr}, "Builtin type: ")), TD(SELECT({...id, value: values},
			Object.entries(window.cmdedit_collections.builtins)
				.filter(([name, blt]) => !blt.name.includes("(deprecated)")) //NOTE: If one is currently in use, it will show up blank on the drop-down
				.sort((a,b) => a[1].name.localeCompare(b[1].name))
				.map(([name, blt]) => OPTION({value: name}, blt.name))
		))]);
	}
	if (typeof values !== "object") return null; //Fixed strings and such
	if (param.subsequent) {id[".subsequent_params"] = param.subsequent; id.className = "builtin-governor";}
	let value = cfg.value_override;
	if (!value) {
		value = propedit[param.attr];
		const m = /^(builtin_param)([0-9]*)$/.exec(param.attr); //As per the other of this regex, currently restricted to builtin_param
		if (m && Array.isArray(propedit[m[1]])) value = propedit[m[1]][m[2] || 0];
	}
	if (values.normalize) value = values.normalize(value);
	if (!values.validate) {
		//If there's no validator function, this is an array, not an object.
		if (values.length === 3 && typeof values[0] === "number") {
			const [min, max, step] = values;
			control = INPUT({...id, type: "number", min, max, step, value});
		} else if (values.length === 0) {
			control = SELECT(id, OPTION({disabled: true}, param.if_empty || "(none)"));
		} else {
			//If this could affect provisions, it needs to be flagged.
			//HACK: Flagging *every* drop-down for now. This causes unnecessary refreshes,
			//but ensures that provisions are correct.
			//CJA 20261125: Only flagging those that are in builtin_param. Were there others
			//that needed this behaviour??
			if (param.attr.startsWith("builtin_param")) id.className = "builtin-governor";
			control = SELECT({...id, value}, values.map(v => OPTION({value: v}, (param.selections||{})[v] || v)));
		}
	}
	else control = values.make_control(id, value, propedit);
	if (!cfg.focus) cfg.focus = control; //TODO: What if control is an array?
	const attr = {};
	if (param.visible && !param.visible(propedit)) attr.hidden = true; //NOTE: This is only updated when a drop-down is changed. So the visibility check should only check drop-downs and things that don't change.
	return TR(attr, [TD(LABEL({htmlFor: "value-" + param.attr}, param.label + ": ")), TD(control)]);
}

function update_governed_params() {
	const children = [...DOM("#params").children];
	const params = [];
	//NOTE: Don't for-of this as we will be mutating the array and need to continue
	//from where we left off
	for (let i = 0; i < children.length; ++i) {
		const gov = children[i].querySelector(".builtin-governor");
		if (!gov) continue;
		//The first param has an ID of "value-builtin_param" and an index of zero.
		//Subsequent have "value-builtin_paramN" for index N.
		let idx = gov.id.slice("value-builtin_param".length);
		children.length = i + 1; //Truncate all subsequent from our array (but leave them in the DOM)
		let governor = gov.value;
		params[idx||0] = governor;
		//Drop-downs can customize their handling by giving the options a
		//data-selector attribute. Currently this is only done for monitors.
		const opt = gov.querySelector(":checked");
		if (opt && opt.dataset.selector) governor = opt.dataset.selector;
		const buildme = gov.subsequent_params?.[governor];
		if (buildme) for (let param of buildme) {
			++idx;
			const curelem = DOM("#value-builtin_param" + idx);
			const value = curelem ? curelem.value : propedit.builtin_param?.[idx];
			children.push(build_element(param, {value_override: value}));
		}
	}
	set_content("#params", children);

	//Also update the displayed provisions, splitting them into regular and depreferred lists
	const prov = Object.entries(provides(propedit, propedit_type_override, params) || {}).map(([v, d]) => [v, provision_label(d)]);
	set_content("#providesdesc", prov.map(([v, d]) => d[0] !== "*" && LI([CODE(v), ": " + d])));
	let havemore = 0;
	set_content("#moreprovidesdesc", prov.map(([v, d]) => d[0] === "*" && (havemore = 1) && LI([CODE(v), ": " + d.slice(1)])));
	DOM("#moreprovides").hidden = !havemore;
}
on("change", ".builtin-governor", update_governed_params);

function format_time_delay(sec) {
	if (sec >= 3600) {
		if (sec % 3600 === 0) return sec / 3600 + "-hour";
		return (Math.floor(sec / 3600) + ":" +
			("0" + Math.floor(sec / 60) % 60).slice(-2) + ":" +
			("0" + (sec % 60)).slice(-2));
	}
	if (sec >= 60) {
		if (sec % 60 === 0) return sec / 60 + "-minute";
		return (Math.floor(sec / 60) + ":" +
			("0" + (sec % 60)).slice(-2));
	}
	return sec + "-second";
}

function format_duration(sec) {
	//Should 5400 seconds be shown as "1.5 hours" rather than "90 minutes"?
	//With that example it could go either way. What if it's 10.5 hours?
	if (+sec === 3600) return "1 hour"; //Special case the singulars
	if (+sec === 60) return "1 minute";
	if (+sec === 1) return "1 second";
	if (+sec === -1) return "till stream reset"; //Where applicable, -1 means "once per stream" or "until the stream resets"
	if (sec >= 3600 && sec % 3600 === 0) return sec / 3600 + " hours";
	if (sec > 60 && sec % 60 === 0) return sec / 60 + " minutes";
	return sec + " seconds";
}

//If you don't have the full type, the stub type might provide partial information.
const stubtypes = {
	builtin: {
		color: "#ee77ee", children: ["message"], label: el => "Builtin",
		typedesc: "Builtin",
	},
}
function stub_type(typename) {
	if (typename.startsWith("builtin_")) return stubtypes.builtin;
}

const builtin_label_funcs = {
	chan_rewards: el => {
		switch ((el.builtin_param||"!!")[1]) { //Note: If it's a legacy string, this will grab one character from it, possibly undefined, and won't match any of the cases.
			case "enable": if (el.builtin_param[2] !== "0") return "Points reward: enable";
			case "disable": return "Points reward: disable";
			case "title": return "Points reward: Set title";
			case "desc": return "Points reward: Set description";
			case "fulfil": return "Points: Done " + el.builtin_param[2];
			case "cancel": return "Points: Refund " + el.builtin_param[2];
		}
		return "Points rewards";
	},
	autoban: el => {
		switch ((el.builtin_param||"!!")[1]) {
			case "ALLOW": return "Automod allow message";
			case "DENY": return "Automod deny message";
		}
		return "Automod Message";
	},
	chan_giveaway: el => {
		switch ((el.builtin_param||"!!")[0]) {
			case "refund": return "Giveaway: Refund";
			case "status": return "Giveaway: Status";
		}
		return "Giveaway tools";
	},
	chan_minigames: el => {
		switch ((el.builtin_param||"!!")[0]) {
			case "boss": return "Minigame: " + el.builtin_param[1] + " boss";
			case "first": return "Minigame: claim " + el.builtin_param[1]; //No need to say "First first"
			case "rps": switch (el.builtin_param[1]) {
				case "predict": return "Minigame: RPS prediction";
				case "complete": return "Minigame: RPS conclusion"; //Mark the prediction as completed
				default: return "Minigame: RPS " + el.builtin_param[1];
			}
		}
		return "Minigame";
	},
	chan_obs: el => {
		if (el.builtin_param) return "OBS: " + el.builtin_param[0]; //A bit weird if it's a legacy string param
		return "OBS Studio";
	},
};
builtin_label_funcs.chan_pointsrewards = builtin_label_funcs.chan_rewards; //Alias the deprecated to the new
function reformat_param(param, idx) {
	if (typeof param === "object") {
		//Complex parameter configurations have a selection of options that map to
		//the subsequent options for that choice.
		let values = Object.keys(param);
		if (values[0] === "\0") values.shift(); //If there's a label (with a NUL key), it'll usually be the first entry.
		else if (values[1] === "\0") values.splice(1, 1); //And if it's not first, it'll be second, following a "" key.
		const selections = { }, subsequent = { };
		values = values.map(s => {
			const [value, ...rest] = s.split("=");
			selections[value] = rest.join("=");
			//The subsequent values need to pick up the indices starting after the current element
			//(which should be the last - behaviour is unpredictable otherwise)
			if (!Array.isArray(param[s])) console.warn("Bad builtin_params - sel", s, "params", param, "values", values, "meaning", param[s]);
			else subsequent[value] = param[s].map((p, i) => reformat_param(p, idx + i + 1));
			return value;
		});
		let label = param["\0"] || "";
		const validator = builtin_validators[label];
		if (validator) {
			values = validator;
			label = values.label;
		}
		return {attr: "builtin_param" + (idx||""), label, values, selections, subsequent};
	}
	if (param[0] === "/") {
		//Simple selection parameters load up the options into a single string.
		let split = param.split("/"); split.shift(); //Remove the empty at the start
		const label = split.shift();
		const selections = { };
		if (split[0].includes("=")) split = split.map(s => {
			//sscanf(s, "%s=%s", string value, string label);
			const [value, ...rest] = s.split("=");
			selections[value] = rest.join("=");
			return value;
		});
		if (split.length === 1) {
			//Special-case some to allow custom client-side code
			split = builtin_validators[split[0]] || split;
		}
		return {attr: "builtin_param" + (idx||""), label, values: split, selections};
	}
	//Input parameters simply ask for a value. "#Label" and "?Label" choose different input types, but otherwise no validation.
	if (param[0] === "#") return {attr: "builtin_param" + (idx||""), label: param.slice(1), values: number};
	if (param[0] === "?") return {attr: "builtin_param" + (idx||""), label: param.slice(1), values: bool_attr};
	return {attr: "builtin_param" + (idx||""), label: param};
}
function builtin_types() {
	const ret = { };
	Object.entries(window.cmdedit_collections.builtins).forEach(([name, blt]) => {
		if (typeof blt.param === "string") blt.param = [blt.param];
		const b = ret["builtin_" + name] = {...stubtypes.builtin,
			label: builtin_label_funcs[name] || (el => blt.name),
			params: blt.param.filter(p => p !== "").map(reformat_param), //Blank entries get excluded as there's nothing to input
			typedesc: blt.desc, provides: blt.vars_provided,
		};
		b.params.unshift({attr: "builtin", values: name});
	});
	return ret;
}

const main_types = {
	anchor_command: {
		color: "#ffff00", fixed: true, children: ["message"],
		label: el => {
			const invok = [];
			const cmdname = DOM("#cmdname").value;
			if (el.access !== "none") {
				const aliases = (el.aliases||"").split(" ").filter(a => a);
				switch (aliases.length) {
					case 0: invok.push(`When ${cmdname} is typed`); break;
					case 1: invok.push(`When ${cmdname} or !${aliases[0]} is typed`); break;
					default: {
						let msg = "When " + cmdname;
						aliases.forEach(a => msg += ", !" + a);
						invok.push(msg + " is typed");
					}
				}
			}
			const auto = automation_to_string(el.automate);
			if (auto) {
				if (auto.includes(':')) invok.push(`At ${auto}`);
				else invok.push(`Every ${auto} minutes`);
			}
			let hack_retain_reward_id = null;
			if (el.redemption) {
				if (rewards[el.redemption]) invok.push(`When '${rewards[el.redemption]}' is redeemed`);
				else {
					//If you have this currently connected to a reward, retain that
					//until such time as the *server* rejects it.
					invok.push("When the chosen reward is redeemed");
					hack_retain_reward_id = el.redemption;
				}
			}
			if (hack_retain_reward_id) {
				//If you load up /pointsrewards with a fragment link specifying a reward command,
				//due to peculiarities of timing and what gets loaded when, the list of rewards
				//won't be available for the drop-down. (Closing and reopening the command editor
				//dialog fixes this.) To ensure that data is not lost, hack in the specific ID of
				//the selected reward as the only one that can be selected.
				if (!reward_ids.length) reward_ids.push(""); //Reinstate the null entry
				if (!rewards[hack_retain_reward_id]) rewards[hack_retain_reward_id] = "selected reward";
				if (!reward_ids.includes(hack_retain_reward_id)) reward_ids.push(hack_retain_reward_id);
				//Residual minor flaw: If you load up the page as described, and then delete the
				//reward that invoked the command that got preloaded, it will be retained on the
				//client, and until you save, will look like there's a spurious reward.
			}

			switch (invok.length) {
				case 0: return "Command name: " + cmdname; //Fallback for inactive commands
				case 1: return invok[0] + "..."; //Common case - a single invocation
				default: return invok.map((msg, i) =>
						!i ? msg :
						(i === invok.length - 1 ? "or " : "")
						+ msg[0].toLowerCase() + msg.slice(1)
					).join(", ") + "...";
			}
		},
		typedesc: ["This is how everything starts. Drag flags onto this to apply them. "
			+ "Restricting access affects who may", BR(), "type the command, but it may still "
			+ "be invoked in other ways even if nobody has access."],
		params: [
			//NOTE: If more are added here, check command_classic.js anchor_props[] to ensure
			//that they will at least round-trip correctly.
			{attr: "aliases", label: "Aliases", values: {...default_handlers,
				normalize: val => (val||"").replace(/!/g, ""),
			}},
			{attr: "access", label: "Access", values: ["", "vip", "mod", "none"],
				selections: {"": "Everyone", vip: "VIPs/mods", mod: "Mods only", none: "Nobody"}},
			{label: "Access controls apply only to chat commands; other invocations are separate."},
			{attr: "visibility", label: "Visibility", values: ["", "hidden"],
				selections: {"": "Visible", hidden: "Hidden"}},
			{label: "Hidden commands do not show up to non-mods."},
			{attr: "automate", label: "Automate", values: {...default_handlers,
				normalize: automation_to_string,
			}},
			{label: [ //TODO: Should I support non-text labels like this?
				"To have this command performed automatically every X minutes, put X here (or X-Y to randomize).",
				BR(), "To have it performed automatically at hh:mm, put hh:mm here.",
			]},
			{attr: "redemption", label: "Redemption", values: reward_ids,
				selections: rewards},
			{label: "Invoke this command whenever some channel points reward is redeemed."},
		],
		provides: {
			"{param}": "Anything typed after the command name",
			"{username}": "Name of the user who entered the command",
			"{uid}": "*Twitch ID of the user who entered the command",
			"{@mod}": "1 if entered by a mod/broadcaster, 0 if not (not applicable to timers or redemptions)",
			"{@sub}": "As above, if entered by a subscriber",
			"{@vip}": "As above, if entered by a VIP",
			"{rewardid}": "*UUID of the channel point reward that triggered this, or blank",
			"{redemptionid}": "*UUID of the precise channel point redemption (for confirm/cancel)",
			"{msgid}": "*ID of the message that caused this command (suitable for replies)",
		},
		width: 400,
		actionlbl: "Edit",
	},
	anchor_trigger: {
		color: "#ffff00", fixed: true, children: ["message"],
		label: el => el.expr2 === "{rewardid}" ? 
				el.expr1 === "-" && el.conditional === "contains" ? "Custom point redemption: any"
				: "Custom point redemption: " + el.expr1
			: el.conditional === "contains" ? (
				el.expr1 ? `When '${el.expr1}' is typed...` : "Every message..."
			) : `When a msg matches ${el.expr1||""} ...`,
		params: [{attr: "conditional", label: "Match type", values: ["contains", "string", "regexp", "number"],
				selections: {contains: "Simple match", string: "Entire text", regexp: "Regular expression", number: "Expression evaluation"}},
			{attr: "casefold", label: "Case insensitive", values: bool_attr},
			{attr: "id", label: null}, //Retain the ID but don't show it for editing
			{attr: "expr1", label: "Search for"},
			{attr: "expr2", label: "Trigger on", values: ["%s", "{rewardid}", "{username}"],
				selections: {"%s": "Message", "{rewardid}": "Channel point redemption", "{username}": "User name"}},
		],
		provides: {
			"{param}": "The entire message",
			"{username}": "Name of the user who entered the triggering message",
			"{uid}": "*Twitch ID of the user who entered the triggering message",
			"{@mod}": "1 if trigger came from a mod/broadcaster, 0 if not",
			"{msgid}": "*ID of the message that caused this command (suitable for replies)",
		},
		width: 400,
		actionlbl: "Edit",
	},
	anchor_special: {
		//Specials are... special. The details here will vary based on which special we're editing.
		color: "#ffff00", fixed: true, children: ["message"],
		label: el => "When " + el.shortdesc[0].toLowerCase() + el.shortdesc.slice(1),
		width: 400,
		actionlbl: "Edit",
	},
	trashcan: {
		color: "#999999", fixed: true, children: ["message"],
		label: el => "Drop trash here to discard",
		typedesc: "Anything dropped here can be retrieved until you next reload, otherwise it's gone forever.",
		actionlbl: "🗑", action: self => {self.message = [""]; repaint();},
		actionactive: self => self.message.length > 1,
	},
	//Types can apply zero or more attributes to a message, each one with a set of valid values.
	//Validity can be defined by an array of strings (take your pick), a single string (fixed value,
	//cannot change), undefined (allow user to type), or an array of three numbers [min, max, step],
	//which define a range of numeric values.
	//If the value is editable (ie not a fixed string), also provide a label for editing.
	//These will be detected in the order they are iterated over.
	delay: {
		color: "#77ee77", children: ["message"], label: el => `Delay ${format_duration(el.delay)}`,
		params: [{attr: "delay", label: "Delay", values: cooldown_length}],
		typedesc: "Delay message(s) by a certain length of time",
	},
	delay_custom: {
		color: "#77ee77", children: ["message"], label: el => `Delay '${el.delay}' seconds`,
		params: [{attr: "delay", label: "Delay (seconds)", values: required}],
		typedesc: "Delay message(s) by a certain length of time - variables may be used here",
	},
	voice: {
		color: "#bbbb33", children: ["message"], label: el => "Voice: " + (voices_available[el.voice] || el.voice),
		params: [{attr: "voice", label: "Voice", values: voiceids, selections: voices_available}],
		typedesc: ["Select a different ", A({href: "voices"}, "voice"), " for messages - only available if alternate voices are authorized"],
	},
	whisper_back: {
		color: "#99ffff", width: 400, label: el => [["🤫 ", ...emotify(el.message)]],
		params: [{attr: "dest", values: "/w"}, {attr: "target", values: "$$"}, {attr: "message", label: "Text", values: text_message}],
		typedesc: "Whisper to the person who ran the command",
	},
	whisper_other: {
		color: "#99ffff", children: ["message"], label: el => "🤫 to " + el.target,
		params: [{attr: "dest", values: "/w"}, {attr: "target", label: "Person to whisper to"}],
		typedesc: "Whisper to a specific person",
	},
	reply_back: {
		color: "#aaeeff", width: 400, label: el => [["🧵 ", ...emotify(el.message)]],
		params: [{attr: "dest", values: "/reply"}, {attr: "target", values: "{msgid}"}, {attr: "message", label: "Text", values: text_message}],
		typedesc: "Reply to the command/message that triggered this (if applicable)",
	},
	reply_other: {
		color: "#aaeeff", children: ["message"], label: el => "🧵 to " + el.target,
		params: [{attr: "dest", values: "/reply"}, {attr: "target", label: "Message ID (UUID)"}],
		typedesc: "Reply to a specific message (by its ID)",
	},
	web_message: {
		color: "#99ffff", children: ["message"], label: el => "🌏 to " + el.target,
		params: [{attr: "dest", values: "/web"}, {attr: "target", label: "Recipient"}, {attr: "destcfg", label: "Response to 'Got it' button"}],
		typedesc: ["Leave a ", A({href: "messages"}, "private message"), " for someone"],
	},
	chain_of_command: {
		color: "#66ee66", label: el => "Chain to " + (el.target ? (el.target.startsWith("!") ? "" : "!") + el.target : "command"),
		params: [
			{attr: "dest", values: "/chain"},
			{attr: "target", label: "Command name"}, //TODO: Make this a drop-down
			{attr: "destcfg", label: "Parameters"},
		],
		typedesc: "Chain to another command (like calling a function)",
	},
	comment: {
		color: "#afafaf", label: el => "// " + (el.message || "Comment"),
		params: [
			{attr: "dest", values: "//"},
			{attr: "message", label: "Comment"},
		],
		typedesc: "Comments have no effect, and can be used to add notes to your commands.",
		width: 400,
	},
	block_comment: {
		color: "#afafaf", children: ["message"], label: el => "/* ... */",
		params: [{attr: "dest", values: "//"}],
		typedesc: "Comments have no effect, and can be used to add notes to your commands.",
	},
	incr_variable: {
		color: "#dd7777", label: el => el.message < 0 ? `Subtract ${-el.message} from $${el.target}$` : `Add ${el.message} to $${el.target}$`,
		params: [{attr: "dest", values: "/set"}, {attr: "destcfg", values: "add"},
			{attr: "target", label: "Variable name"}, {attr: "message", label: "Increment by"}],
		typedesc: ["Update a variable. Can be accessed as $varname$ in this or any other command.", BR(),
			"Use ", CODE("*varname"), " for a per-user variable, and/or ", CODE("varname?"), " for ephemeral."],
	},
	incr_variable_complex: {
		color: "#dd7777", children: ["message"], label: el => `Add onto $${el.target}$`,
		params: [{attr: "dest", values: "/set"}, {attr: "destcfg", values: "add"},
			{attr: "target", label: "Variable name"},],
		typedesc: ["Capture message as a variable update. Can be accessed as $varname$ in this or any other command.", BR(),
			"Use ", CODE("*varname"), " for a per-user variable, and/or ", CODE("varname?"), " for ephemeral."],
	},
	set_variable: {
		color: "#dd7777", label: el => el.message ? `Set $${el.target}$ to ${el.message}` : `Empty out $${el.target}$`,
		params: [{attr: "dest", values: "/set"}, {attr: "target", label: "Variable name"}, {attr: "message", label: "New value"}],
		typedesc: ["Change a variable. Can be accessed as $varname$ in this or any other command.", BR(),
			"Use ", CODE("*varname"), " for a per-user variable, and/or ", CODE("varname?"), " for ephemeral."],
	},
	set_variable_complex: {
		color: "#dd7777", children: ["message"], label: el => `Change variable $${el.target}$`,
		params: [{attr: "dest", values: "/set"}, {attr: "target", label: "Variable name"},],
		typedesc: ["Capture message into a variable. Can be accessed as $varname$ in this or any other command.", BR(),
			"Use ", CODE("*varname"), " for a per-user variable, and/or ", CODE("varname?"), " for ephemeral."],
	},
	force_chat: {
		color: "#dd7777", children: ["message"], label: el => "Chat bypass",
		params: [{attr: "dest", values: ""}],
		typedesc: "Force a message to be sent into chat, rather than captured",
	},
	foreach: {
		color: "#66ee66", children: ["message"], label: el => el.collection && el.iterator ? "For each " + el.collection + " as " + el.iterator : "For each...",
		params: [{attr: "mode", values: "foreach"},
			{attr: "collection", label: "Collection", values: required}, //TODO: Select from known array values in scope
			{attr: "iterator", label: "Named as", values: required}],
		typedesc: "Do something for every item in a collection.",
		provides: (el, vars) => {
			const coll = provision_type(vars[el.collection] || "");
			if (Array.isArray(coll) && coll.length === 1) //If the type is an array of one thing, it's a collection, and we have the type of its element(s)
				return {[el.iterator]: coll[0]};
			return {[el.iterator]: "The current item"}; //Unknown collection, give a default
		},
	},
	foreach_vars: {
		color: "#66ee66", children: ["message"], label: el => "For each user with vars",
		params: [{attr: "mode", values: "foreach"},
			{attr: "variable", label: "Variable name", values: required}],
		typedesc: ["Do something for every person for whom we have variables recorded. This user's variables", BR(),
			"will be available with the name ", CODE("each*"), " for any variable. Specify a variable name to", BR(),
			"include only users with it set, and to sort descending by that variable's value."],
	},
	foreach_chatter: {
		color: "#66ee66", children: ["message"], label: el => +el.participant_activity ? "For each active chatter" : "For each person in chat",
		params: [{attr: "mode", values: "foreach"},
			{attr: "participant_activity", label: "Active in the past X seconds", values: [0, 86400, 1]},],
		typedesc: ["Do something for every person in chat (active time of 0) or everyone who has been", BR(),
			"active recently (eg 300 = five minutes). This user's variables will be available with the", BR(),
			"name ", CODE("each*"), " for any variable."],
	},
	wrap: {
		color: "#ee7777", children: ["message"], label: el => "Gather and wrap",
		params: [{attr: "mode", values: "wrap"},
			{attr: "prefix", label: "Prefix"},
			{attr: "suffix", label: "Suffix"},
			{attr: "joiner", label: "Joiner between pieces"}],
		typedesc: "Join all messages inside this and then wrap them into 500-character messages.",
	},
	conditional_string: {
		color: "#7777ee", children: ["message", "otherwise"], label: el => [
			el.conditional === "string" ? (el.expr1 && el.expr2 ? "If " + el.expr1 + " == " + el.expr2 : el.expr1 ? "If " + el.expr1 + " is blank" : "String comparison")
				: el.conditional === "contains" ? "Includes string"
				: el.conditional === "regexp" ? "Regular expression"
				: "?? unknown condition ??",
			"Otherwise:",
		],
		params: [
			{attr: "conditional", label: "Condition type", values: ["string", "contains", "regexp"],
				selections: {string: "String equals", contains: "Includes string", regexp: "Regular expression"}},
			{attr: "casefold", label: "Case insensitive", values: bool_attr},
			{attr: "expr1", label: "Expression 1"}, {attr: "expr2", label: "Expression 2"},
		],
		typedesc: "Make a decision - if THIS is THAT, do one thing, otherwise do something else.",
	},
	conditional_number: {
		color: "#7777ee", children: ["message", "otherwise"], label: el => ["Numeric computation", "If it's zero/false:"],
		params: [{attr: "conditional", values: "number"}, {attr: "expr1", label: "Expression"}],
		typedesc: "Make a decision - if the result's nonzero, do one thing, otherwise do something else.",
	},
	conditional_spend: {
		color: "#7777ee", children: ["message", "otherwise"], label: el => ["Spend " + el.expr2 + " " + el.expr1, "If it's zero/false:"],
		params: [{attr: "conditional", values: "spend"},
			{attr: "expr1", label: "Variable to spend from"},
			{attr: "expr2", label: "Amount to spend"},
		],
		typedesc: "Spend some of a bot-managed value. Subtracts from the variable but won't let it go below zero.",
	},
	cooldown: {
		color: "#aacc55", children: ["message", "otherwise"], label: el => [
			el.cdlength < 0 ? "Once per stream" : format_time_delay(el.cdlength) + " cooldown",
			"If on cooldown:"
		],
		params: [{attr: "conditional", values: "cooldown"},
			{attr: "cdlength", label: "Delay", values: cooldown_length},
			{attr: "cdname", label: "Tag (optional)", values: cooldown_name},
			{attr: "cdqueue", label: "Queue", values: bool_attr}],
		typedesc: ["Prevent the command from being used too quickly. If it's been used recently, the second block happens instead.",
			BR(), "To have several commands share a cooldown, put the same tag in each one (any word or phrase will do)."],
	},
	try_catch: {
		color: "#ff8800", children: ["message", "otherwise"], label: el => ["Catch errors", "If error happens:"],
		params: [{attr: "conditional", values: "catch"}],
		typedesc: ["Put something that might fail in the first block. If it fails, the second block will run.",
			BR(), "Inside the second block, use {error} to describe the problem."],
	},
	randrot: {
		color: "#ee7777", children: ["message"], label: el => (
			el.mode === "rotate" ? "Rotate"
			: el.mode === "switch" ? (el.switchon ? "Switch on " + el.switchon : "Switch")
			: "Randomize"),
		params: [{attr: "mode", label: "Mode", values: ["random", "rotate", "switch"],
				selections: {random: "Random", rotate: "Rotate", switch: "Switch"}},
			{attr: "rotatename", label: "Tag (optional)", values: cooldown_name, //Reuses the cooldown_name handler to hide any autogenerated ones and per-user status
				visible: el => el.mode === "rotate"},
			{attr: "switchon", label: "Switch on", visible: el => el.mode === "switch"}],
		typedesc: el => [
			"Each time this is triggered, pick one child and show it. ",
			el.mode === "random" ? "It will be chosen at random."
			: el.mode === "rotate" ? ["Rotation can specify a",
				BR(), "synchronization tag so multiple commands can rotate together."]
			: el.mode === "switch" ? ["Switching on some",
				BR(), "value will select the Nth option after evaluating that number."]
			: "Choose from randomized, rotating, or switching.", //Won't normally be seen.
		],
	},
	weight: {
		color: "#ee7777", children: ["message"], label: el => "Chance: " + (el.weight || 1),
		params: [{attr: "weight", label: "Weight", values: numeric}],
		typedesc: ["When inserted into a Random selector, this one will have a greater chance",
			BR(), "of being selected. (Non-weighted entries have a weight of 1.)"],
	},
};
//Low-priority types. These could potentially also match something from main_types, so they are down here
//so that they get checked last.
const post_types = {
	text: {
		color: "#77eeee", width: 400, label: el => [emotify(el.message, el)],
		params: [{attr: "message", label: "Text", values: text_message}],
		typedesc: "Send a message in the channel or execute a slash command.",
	},
	group: {
		color: "#66dddd", children: ["message"], label: el => "Group",
		typedesc: "Group some elements for convenience. Has no inherent effect.",
	},
	flag: {
		color: "#aaddff", label: el => [[{sprite: el.sprite}]],
		style: "flag", width: 25,
		actionlbl: null,
	},
	dragflag: {
		color: "#aaddff", label: el => [[{sprite: el.sprite}, " " + el.desc]],
		style: "flag", width: 150,
		actionlbl: null,
	},
};
let types = {...main_types, ...post_types};
window.cmdedit_collections.register(() => {
	types = {...main_types, ...builtin_types(), ...post_types};
	//If we have pointsrewards, remap it into something more useful.
	//Note that the rewards mapping is allowed to have loose entries in it, as long as reward_ids is
	//accurate and contains no junk.
	//Reset by mutating, NOT by reassigning, as there will likely be other references to these.
	for (let r in rewards) delete rewards[r];
	reward_ids.length = 0;
	rewards[""] = ""; reward_ids.push(""); //There should generally be a blank entry for "none".
	window.cmdedit_collections.pointsrewards.forEach(r => {rewards[r.id] = r.title; reward_ids.push(r.id);});
	if (reward_ids.length === 1) reward_ids.length = 0; //However, if there are no rewards whatsoever, show the dropdown differently
	for (let v in voices_available) if (v) delete voices_available[v];
	voiceids.length = 1; //Just keep the blank entry.
	Object.keys(window.cmdedit_collections.voices).forEach(id => {
		voices_available[id] = window.cmdedit_collections.voices[id].name;
		voiceids.push(id);
	});
});

//Encapsulation breach: If there's a #cmdname, it's going to affect the command_anchor.
on("change", "#cmdname", e => repaint());

function type_children(type) {
	if (types[type]) return types[type].children || [];
	//If builtins haven't been loaded, or if it's a broken (eg renamed) builtin, it still has the same children.
	if (type.startsWith("builtin_")) return ["message"];
	throw new Error("Unrecognized type " + type);
}

const path_cache = { };
function element_path(element) {
	if (element === "") return {totheight: 30}; //Simplify height calculation
	//Calculate a cache key for the element. This should be affected by anything that affects
	//the path/clickable area, but not things that merely affect display (colour, text, etc).
	let cache_key = element.type;
	const type = types[element.type] || stub_type(element.type);
	if (!type) return {totheight: 30}; //No info available, maybe something isn't loaded?
	for (let attr of type.children || []) {
		const childset = element[attr] || [""];
		cache_key += "[" + childset.map(c => element_path(c).totheight).join() + "]";
	}
	if (path_cache[cache_key]) return path_cache[cache_key];
	const path = new Path2D;
	const width = type.width || 200;
	path.moveTo(0, 0);
	if (type.style === "flag") {
		path.lineTo(width, 0);
		path.bezierCurveTo(width + 4, 12, width - 4, 5, width, 20); //Curve on the edge of the flag
		path.lineTo(5, 20);
		path.lineTo(5, 35);
		path.lineTo(0, 35);
		path.closePath();
		return path_cache[cache_key] = {path, connections: [], totheight: 30, labelpos: [14]};
	}
	path.lineTo(width, 0);
	path.lineTo(width, 30);
	let y = 30;
	const connections = [], labelpos = [20];
	if (type.children) for (let i = 0; i < type.children.length; ++i) {
		if (i) {
			//For second and subsequent children, add a separator bar and room for a label.
			path.lineTo(width, y);
			path.lineTo(width, y += 20);
			labelpos.push(y - 5);
		}
		const childset = element[type.children[i]];
		if (childset) for (let c = 0; c < childset.length; ++c) {
			connections.push({x: 10, y, name: type.children[i], index: c});
			path.lineTo(10, y);
			path.lineTo(10, y + 5);
			path.arc(10, y + 15, 10, Math.PI * 3 / 2, Math.PI / 2, false);
			path.lineTo(10, y += element_path(childset[c]).totheight);
		}
		path.lineTo(10, y += 10); //Leave a bit of a gap under the last child slot to indicate room for more
	}
	path.lineTo(0, y);
	path.lineTo(0, 30);
	if (!type.fixed) { //Object has a connection point on its left edge
		path.lineTo(0, 25);
		path.arc(0, 15, 10, Math.PI / 2, Math.PI * 3 / 2, true);
	}
	path.closePath();
	return path_cache[cache_key] = {path, connections, totheight: y, labelpos};
}
const actives = [
	//Generic anchor controlled by the caller
	{type: "anchor_trigger", x: 10, y: 45, message: [""]}, //Stick with Trigger and you'll live (unless the basis object changes the type)
];
const favourites = [];
const trays = { };
const tray_tabs = [
	{name: "Default", color: "#efdbb2", items: [
		{type: "text", message: "Simple text message"},
		{type: "randrot", mode: "random"},
		{type: "conditional_string", conditional: "string", expr1: "{param}"},
		{type: "voice", voice: ""},
		{type: "builtin_calc", builtin_param: "1 + 2 + 3",
			message: [{type: "text", message: "That works out to: {result}"}]},
	]},
	{name: "Alternate delivery", color: "#f7bbf7", items: [
		{type: "whisper_back", message: "Shh! This is a whisper!"},
		{type: "whisper_other", target: "{param}", message: [{type: "text", message: "Here's a whisper!"}]},
		{type: "reply_back", message: "Join the thread!"},
		{type: "web_message", target: "{param}", message: [
			{type: "text", message: "This is a top secret message."},
		]},
		{type: "set_variable", target: "deaths", message: "0"},
		{type: "incr_variable", target: "deaths", message: "1"},
		{type: "delay", delay: "1"},
	]},
	{name: "Control Flow", color: "#bbbbf7", items: [
		{type: "conditional_spend", expr1: "*points", expr2: "5"},
		{type: "conditional_number", expr1: "$deaths$ > 10"},
		//{type: "conditional_string", conditional: "regexp", expr1: "[Hh]ello", expr2: "{param}"},
		{type: "chain_of_command", target: "", destcfg: ""},
		{type: "foreach"},
		{type: "comment"},
		{type: "block_comment"},
		//NOTE: Even though they're internally conditionals too, cooldowns don't belong in this tray.
	]},
	{name: "Interaction", color: "#ffffbb", items: [
		{type: "builtin_shoutout", builtin_param: "%s"},
		{type: "builtin_chan_labels"},
		{type: "builtin_uservars"},
		{type: "builtin_tz", builtin_param: "Los Angeles"},
	]},
	{name: "Advanced", color: "#bbffbb", items: [
		{type: "builtin_chan_rewards", builtin_param: ["", "cost", "100"]},
		{type: "randrot", mode: "rotate"},
		{type: "weight", weight: 2},
		{type: "cooldown", cdlength: "30", cdname: ""},
		{type: "foreach_vars"},
		{type: "foreach_chatter", "participant_activity": "300"},
	]},
	{name: "Extras", color: "#7f7f7f", items: [ //I'm REALLY not happy with these names.
		{type: "builtin_chan_monitors"},
		{type: "builtin_chan_giveaway"},
		{type: "builtin_hypetrain"},
		{type: "try_catch"},
	]},
];
const seen_types = {trashcan: 1};
function make_template(el, par) {
	if (el === "") return;
	//Remove this element from actives if present. Note that this is quite inefficient
	//on recursive templates, but I don't really care.
	const idx = actives.indexOf(el);
	if (idx !== -1) actives.splice(idx, 1);
	el.template = true;
	if (par) el.parent = par;
	seen_types[el.type] = 1;
	for (let attr of type_children(el.type)) {
		if (!el[attr]) el[attr] = [""];
		else ensure_blank(el[attr]).forEach((e, i) => make_template(e, [el, attr, i]));
	}
}
const _hotkeys = "qwertyuop"; //Skip i b/c "insert"
tray_tabs.forEach((t, i) => {
	t.hotkey = i + 1;
	(trays[t.name] = t.items).forEach((e, k) => {make_template(e); e.hotkey = _hotkeys[k];});
});
//Search for any type that can't be created from a template
//There are a number that you can't directly create, eg group, but that's fine. Others, it may be
//worth checking for.
if (0) for (let t in types) if (!seen_types[t]) {
	if (t.startsWith("anchor_") || t.endsWith("flag")) continue;
	if (!t.startsWith("builtin_")) console.log("UNSEEN TYPE", t); //Audit to ensure that we have all the ones that matter
}
let current_tray = "Default";
const trashcan = {type: "trashcan", message: [""]};
const specials = [trashcan];
let facts = []; //FAvourites, Current Tray, and Specials. All the elements in the templates column.
function refactor() {facts = [].concat(favourites, trays[current_tray], specials);}
const tab_width = 15, tab_height = 70;
const tray_x = canvas.width - tab_width - 5; let tray_y; //tray_y is calculated during repaint
const template_x = tray_x - 210, template_y = 10;
const paintbox_x = 250, paintbox_height = 40;
const paintbox_width = 250; //Should this be based on the amount of stuff in it?
let traytab_path = null, paintbox_path = null;
let dragging = null, dragbasex = 50, dragbasey = 10;

//Each flag set, identified by its attribute name, offers a number of options.
//Each option has an emoji icon, optionally a colour, and a long desc used when dragging.
//There must always be an empty-string option, which is also used if the attribute isn't set.
const flags = {
	access: {
		"none": {sprite: "🔒", desc: "Access: None"},
		"mod": {sprite: "🗡️", color: "#44bb44", desc: "Access: Mods"},
		"vip": {sprite: "💎", color: "#ff88ff", desc: "Access: Mods/VIPs"},
		"": {sprite: "👪", desc: "Access: Everyone"},
	},
	visibility: {
		"": {sprite: "🌞", desc: "Public command"},
		"hidden": {sprite: "🌚", desc: "Secret command"},
	},
};
function make_flag_flags() {
	let x = paintbox_x;
	for (let attr in flags) {
		for (let value in flags[attr]) {
			const f = flags[attr][value];
			f.type = "flag"; f.template = true;
			f.x = x += 30; f.y = 2;
			f.attr = attr; f.value = value;
			specials.push(f);
		}
		x += 20;
	}
}
make_flag_flags(); refactor();

const textlimit_cache = { };
function limit_width(ctx, txt, width) {
	const key = ctx.font + ":" + width + ":" + txt;
	if (textlimit_cache[key]) return textlimit_cache[key];
	//Since we can't actually ask the text renderer for character positions, we have to do it ourselves.
	//First try: See if the entire text fits.
	let metrics = ctx.measureText(txt);
	if (width === "") return textlimit_cache[key] = metrics.width; //Actually we're just doing a cached measurement.
	if (metrics.width <= width) return textlimit_cache[key] = txt; //Perfect, all fits.
	//We have to truncate. Second try: The other extreme - a single ellipsis.
	if (limit_width(ctx, "…", "") > width) return ""; //Wow that is super narrow... there's no hope for you.
	//Okay. So we can fit an ellipsis, but not the whole text. Search for the truncation
	//that fits, but such that even a single additional character wouldn't.
	//Our first guess is the proportion of the string that would fit, if every character
	//had the same width.
	let guess = Math.floor((width / metrics.width) * txt.length);
	let fits = 0, spills = 0; //These will never legitly be zero, since a length of 1 should fit
	//Having made a guess based on an assumption which, while technically invalid, is actually
	//fairly plausible for most text, we then jump four characters at a time to try to find a
	//span that contains the limit. From that point, we binary search (which should take exactly
	//two more steps) to get our final result. Under normal circumstances, the first two guesses
	//will already span the goal, so the total number of probes will be four, plus the full text
	//above; if the text is a bit more skewed, it might be five. This is better than a naive
	//binary search for any text longer than 32 characters, and anything shorter than that will
	//fit anyway. The flip side is that pathological examples like "w"*30 + "i"*1000 will take
	//ridiculously large numbers of probes to try to resolve. I don't think that's solvable.
	while (!fits || !spills || (spills - fits) > 1) {
		const w = limit_width(ctx, txt.slice(0, guess) + "…", "");
		if (w <= width) fits = guess; else spills = guess;
		if (!fits) guess -= guess > 4 ? 4 : 1;
		else if (!spills) guess += guess < txt.length - 4 ? 4 : 1;
		else guess = Math.floor((fits + spills) / 2);
		if (guess === fits || guess === spills) break; //Shouldn't happen, but just in case...
	}
	return textlimit_cache[key] = txt.slice(0, fits) + "…";
}

const image_cache = {}; //Never emptied; if you use a lot of different emotes in your text, this will grow until you refresh the page.
function preload_icon(url, needed) { //Set needed to true to trigger a repaint as soon as this is loaded
	image_cache[url] = IMG({src: url, crossOrigin: "anonymous", onload: needed && repaint});
}
//TODO: Pick up all of these in some declarative way
["/static/MustardMineSquavatar.png"].forEach(icon => preload_icon(icon));
image_cache[""] = IMG({src: spritesheet[""]});

let max_descent = 0;
let draw_focus_ring = false; //Set to true when keyboard changes focus, false when mouse does
function draw_at(ctx, el, parent, reposition) {
	if (el === "") return;
	if (reposition) {el.x = parent.x + reposition.x; el.y = parent.y + reposition.y;}
	const path = element_path(el);
	max_descent = Math.max(max_descent, (el.y|0) + path.totheight);
	const type = types[el.type] || stub_type(el.type);
	ctx.save();
	ctx.translate(el.x|0, el.y|0);
	ctx.fillStyle = el.color || type.color;
	ctx.fill(path.path);
	const fallback = draw_focus_ring && canvas.querySelector('[key="' + el.key + '"]');
	if (fallback) {
		//Unfortunately this will cause a lot of snap scrolling. So we snap right back.
		const scr = canvas.parentElement.scrollTop;
		ctx.drawFocusIfNeeded(path.path, fallback);
		canvas.parentElement.scrollTop = scr;
		//TODO: Check if this path is on screen, and if not, don't snap back.
	}
	let right_margin = 4;
	if (type.actionlbl !== null) { //Set to null to force there to be no action link
		let x = (type.width||200) - right_margin, y = path.labelpos[0];
		const lbl = type.actionlbl || "🖉";
		if (!el.actionlink) {
			//Assuming that the font size is constant, the position and size of this
			//box relative to the element won't ever change. If anything changes it,
			//clear out el.actionlink to force it to be recalculated.
			const size = ctx.measureText(lbl);
			//The text will be right-justified, so its origin is shifted left by the width.
			const origin = x - (size.actualBoundingBoxRight - size.actualBoundingBoxLeft);
			el.actionlink = {
				left: origin + size.actualBoundingBoxLeft - 2,
				right: origin + size.actualBoundingBoxRight + 2,
				top: y - size.actualBoundingBoxAscent - 1,
				bottom: y + 2,
			};
		}
		const wid = el.actionlink.right - el.actionlink.left;
		x -= wid - 4;
		const active = type.actionactive ? type.actionactive(el) : true; //Default is always active
		ctx.fillStyle = active ? "#0000FF" : "#000000";
		ctx.fillText(lbl, x, y);
		//Drawing a line is weirdly nonsimple. Let's cheat and draw a tiny rectangle.
		if (active) ctx.fillRect(el.actionlink.left + 2, y + 2, wid - 3, 1);
		right_margin += wid;
	}
	ctx.fillStyle = "black";
	const labels = arrayify(type.label(el));
	if (!Array.isArray(labels[0])) labels[0] = [labels[0]];
	let label_x = 20;
	if (type.style === "flag") label_x = 6; //Hack!
	else if (el.template) labels[0].unshift("⯇ ");
	else if (!type.fixed) labels[0].unshift("⣿ ");
	if (draw_focus_ring && el.hotkey) labels[0].unshift("[" + el.hotkey + "] "); //FIXME: Ugly
	const minsize = limit_width(ctx, "…", ""); //Once we have less than this amount of space, stick in an ellipsis and stop.
	for (let i = 0; i < labels.length; ++i) {
		let x = label_x;
		const parts = arrayify(labels[i]);
		//If there are any whitespace-only parts at the end, drop them. They don't need to be rendered,
		//especially not if it triggers ellipsization.
		while (parts.length > 1 && typeof parts[parts.length - 1] === "string" && parts[parts.length - 1].trim() === "")
			parts.pop();
		for (let j = 0; j < parts.length; ++j) {
			const part = parts[j];
			//Would be nice if "for (let part of arrayify(labels[i]))" would allow me to know when it's the last one.
			//Note that, if there's anything after this one and we couldn't fit an ellipsis after this one, we will
			//skip it and just put the ellipsis - even if the last node would have been very narrow. The small minsize
			//means that this won't often cause problems.
			let remaining = (type.width || 200) - x - right_margin;
			if (j < parts.length - 1) remaining -= minsize;
			if (typeof part === "string") {
				const drawme = limit_width(ctx, part, remaining);
				ctx.fillText(drawme, x, path.labelpos[i]);
				if (drawme !== part) break; //If we ellipsize, don't draw anything further.
				x += ctx.measureText(part).width; //This might be duplicating work. It also might not be necessary, if this is the last part in the label.
			} else if (part.icon) {
				const img = image_cache[part.icon];
				if (!img) {preload_icon(part.icon, true); continue;}
				if (!img.naturalWidth) continue; //Probably not loaded yet
				const scale = 24 / img.naturalHeight;
				const wid = img.naturalWidth * scale + 6; //Give images a bit of extra gap (2px each side)
				if (remaining < wid - 2) {ctx.fillText("…", x, path.labelpos[i]); break;}
				//Height above the baseline is a bit tricky to measure, this is kinda eyeballed for aesthetics.
				ctx.drawImage(img, x + 3, path.labelpos[i] - 16, img.naturalWidth * scale, 24);
				x += wid;
			} else if (part.sprite) {
				if (!spritesheet[part.sprite]) {console.warn("Need sprite for", part.sprite); continue;}
				//All sprites get 16x16px of space. Of that, 1px is the gap after, and we can include the sprite if it fits without that.
				if (remaining < 15) {ctx.fillText("…", x, path.labelpos[i]); break;}
				const img = image_cache[""];
				if (!img?.naturalWidth) continue; //As above, probably not loaded yet. Note that this should be preloaded on startup.
				ctx.drawImage(img, 0, spritesheet[part.sprite], 16, 16, x, path.labelpos[i] - 10, 16, 16);
				x += 16;
			}
		}
	}
	ctx.stroke(path.path);
	let flag_x = 220;
	for (let attr in flags) {
		const flag = flags[attr][el[attr]];
		if (flag && el[attr] !== "") {
			draw_at(ctx, {...flag, x: flag_x -= 30, y: -24});
		}
	}
	ctx.restore();
	const children = type.children || [];
	let conn = path.connections, cc = 0;
	for (let i = 0; i < children.length; ++i) {
		const childset = el[children[i]];
		for (let c = 0; c < childset.length; ++c) {
			draw_at(ctx, childset[c], el, conn[cc++]);
		}
	}
}

function rebuild_spritesheet(height) {
	if (!height) height = 18;
	const canvas = choc.CANVAS({width: 16, height});
	const ctx = canvas.getContext("2d");
	ctx.fillStyle = "black";
	ctx.textBaseline = "top"; //Measure text from the top left, not the baseline - lets us use DOM measurement for pixel positions
	initctx(ctx); //Set up the styles to match the main canvas
	const sprites = { };
	let y = 1;

	function add_sprite(text) {
		if (!text || sprites[text]) return; //Already got this one
		ctx.fillText(text, 0, y);
		sprites[text] = y;
		y += 18;
	}

	for (let attr in flags)
		for (let value in flags[attr])
			add_sprite(flags[attr][value].sprite);
	//Add any other sources of sprites

	if (y > height) return rebuild_spritesheet(y);
	sprites[""] = canvas.toDataURL();
	console.log("Click back on the page...");
	setTimeout(() => {
		navigator.clipboard.writeText(JSON.stringify(sprites));
		console.log("Copied to clipboard.");
	}, 1000);
}
window.rebuild_spritesheet = rebuild_spritesheet;

function render(set, y) {
	set.forEach(el => {
		el.x = template_x; el.y = y;
		draw_at(ctx, el);
		y += element_path(el).totheight + 10;
	});
}
//NOTE: The color *must* be a string of the form "#rrggbb" as it will have alpha added
function boxed_set(set, color, desc, y, minheight) {
	const h = Math.max(set.map(el => element_path(el).totheight + 10).reduce((x,y) => x + y, 30), minheight || 0);
	ctx.save();
	ctx.fillStyle = color;
	ctx.fillRect(template_x - 10, y, 220, h);
	ctx.strokeRect(template_x - 10, y, 220, h);
	ctx.fillStyle = "black";
	ctx.fillText(desc, template_x + 15, y + 19, 175);
	ctx.beginPath();
	ctx.rect(template_x - 9, y, 218, h);
	ctx.clip();
	render(set, y + 30);
	//Fade wide elements out by overlaying them with the background colour in ever-increasing alpha
	const fade_right = ctx.createLinearGradient(template_x + 200, 0, template_x + 210, 0);
	fade_right.addColorStop(0, color + "00");
	fade_right.addColorStop(1, color);
	ctx.fillStyle = fade_right;
	ctx.fillRect(template_x + 200, y, 10, h);
	ctx.restore();
	return y + h + 10;
}

let next_key_idx = 1;
function repaint() {
	ctx.clearRect(0, 0, canvas.width, canvas.height);
	max_descent = 600; //Base height, will never shrink shorter than this
	tray_y = boxed_set(favourites, "#eeffee", "> Drop here to save favourites <", template_y);
	//Draw the tabs down the side of the tray
	let tab_y = tray_y + tab_width, curtab = null;
	if (!traytab_path) {
		traytab_path = new Path2D;
		traytab_path.moveTo(0, 0);
		traytab_path.lineTo(tab_width, tab_width);
		traytab_path.lineTo(tab_width, tab_height - tab_width / 2);
		traytab_path.lineTo(0, tab_height + tab_width / 2);
	}
	for (let tab of tray_tabs) {
		tab.y = tab_y;
		if (tab.name === current_tray) curtab = tab; //Current tab is drawn last in case of overlap
		else {
			ctx.save();
			ctx.translate(tray_x, tab_y);
			ctx.fillStyle = tab.color;
			ctx.fill(traytab_path);
			ctx.stroke(traytab_path);
			ctx.fillStyle = "black";
			ctx.fillText(tab.hotkey, 3, 43);
			ctx.restore();
		}
		tab_y += tab_height;
	}
	tab_y += tab_width * 3 / 2;
	let spec_y = boxed_set(trays[current_tray], curtab ? curtab.color : "#00FF00", "Current tray: " + current_tray, tray_y, tab_y - tray_y);
	if (curtab) {
		//Draw the current tab
		ctx.save();
		ctx.translate(tray_x, curtab.y);
		//Remove the dividing line. It might still be partly there but this makes the tab look connected.
		ctx.strokeStyle = curtab.color;
		ctx.strokeRect(0, 0, 0, tab_height + tab_width / 2);
		ctx.fillStyle = curtab.color; ctx.strokeStyle = "black";
		ctx.fill(traytab_path);
		ctx.stroke(traytab_path);
		ctx.fillStyle = "black";
		ctx.fillText(curtab.hotkey, 3, 43);
		ctx.restore();
	}
	trashcan.x = template_x; trashcan.y = spec_y + 25;

	if (!paintbox_path) {
		paintbox_path = new Path2D;
		paintbox_path.moveTo(0, 0);
		paintbox_path.lineTo(tab_width, paintbox_height);
		paintbox_path.lineTo(paintbox_width - tab_width, paintbox_height);
		paintbox_path.lineTo(paintbox_width, 0);
	}
	ctx.save();
	ctx.translate(paintbox_x, 0);
	ctx.fillStyle = "#efdbb2";
	ctx.fill(paintbox_path);
	ctx.stroke(paintbox_path);
	ctx.restore();
	specials.forEach(el => draw_at(ctx, el));

	const focus = document.activeElement?.getAttribute("key");
	if (next_key_idx > 0) replace_content(canvas, actives.map((el, idx) => {
		if (!el.key) el.key = next_key_idx++;
		const label = types[el.type].label(el);
		//CJA 20251006: What is this div actually used for? Does it need to display images
		//correctly, or can it use a simplified version? For now, stripping out all images.
		if (Array.isArray(label) && Array.isArray(label[0]))
			label.forEach(lbl => lbl.forEach((part, i) => typeof part !== "string" && (lbl[i] = "")));
		return lindt.DIV({key: el.key, tabindex: idx}, label);
	}));
	const focusel = focus && canvas.querySelector('[key="' + focus + '"]');
	if (focusel) focusel.focus({preventScroll: true});
	actives.forEach(el => el.parent || el === dragging || draw_at(ctx, el));
	//if (focus) repaint_that_element(); //TODO: Repaint the element with focus, or at least its focus ring
	if (dragging) draw_at(ctx, dragging); //Anything being dragged gets drawn last, ensuring it is at the top of z-order.
	if (max_descent != canvas.height) {canvas.height = max_descent; initctx(ctx); repaint();}
}
repaint();

function save_favourites() {ws_sync.send({cmd: "prefs_update", cmd_favourites: favourites.map(element_to_message)})}
function load_favourites(favs) {
	if (!Array.isArray(favs)) return;
	const newfavs = favs.map(f => message_to_element(f, el => el));
	favourites.splice(0); //Replace all favs with the loaded ones.
	for (let f of newfavs) {
		if (!is_favourite(f)) {make_template(f); favourites.push(f);}
	}
	refactor(); repaint();
}
ws_sync.prefs_notify("cmd_favourites", fav => load_favourites(fav));
load_favourites(ws_sync.get_prefs().cmd_favourites); //In case it's already been fetched once we load

function remove_child(childset, idx) {
	while (++idx < childset.length) {
		const cur = childset[idx - 1] = childset[idx];
		if (cur === "") continue;
		//assert cur.parent is array
		//assert cur.parent[0][cur.parent[1]] is childset
		cur.parent[2]--;
	}
	childset.pop(); //assert returns ""
}

//Check if an element contains the given (x,y) position.
//If this or any of its children contains it, return the child which does.
function element_contains(el, x, y) {
	if (el === "") return null; //Empty slots contain nothing.
	if (ctx.isPointInPath(element_path(el).path, x - el.x, y - el.y)) return el;
	for (let attr of type_children(el.type))
		for (let child of el[attr] || []) {
			let c = element_contains(child, x, y);
			if (c) return c;
		}
	return null;
}

//TODO maybe: Have some kind of binary space partitioning that makes this less inefficient.
function element_at_position(x, y, filter) {
	for (let el of actives) {
		//Actives check only themselves, because children of actives are themselves actives,
		//and if you grab a child out of an element, it should leave its parent and go and
		//cleave to its mouse cursor.
		if (filter && !filter(el)) continue;
		if (ctx.isPointInPath(element_path(el).path, x - el.x, y - el.y)) return el;
	}
	for (let el of facts) {
		if (filter && !filter(el)) continue;
		//With facts, also descend to children - but if one matches, return the top-level.
		if (element_contains(el, x, y)) return el;
	}
}

function clone_template(t, par) {
	if (t === "") return "";
	const el = {...t};
	delete el.template;
	delete el.key;
	if (el.type === "flag") el.type = "dragflag"; //Hack - dragging a flag unfurls it (and doesn't add an active element)
	else actives.push(el);
	if (par && el.parent) el.parent[0] = par;
	else delete el.parent;
	delete el.hotkey;
	for (let attr of type_children(el.type))
		el[attr] = el[attr].map(e => clone_template(e, el));
	return el;
}

/* By default, we only support drag within the same canvas.

EXPERIMENTAL FEATURE, probably incomplete, definitely buggy: Use external drag-and-drop.
This allows elements to be dragged from one canvas to another. Unfortunately it conflicts
with the default (intra-canvas) drag, and as such, needs to be at least as clean, or it's
not worth switching to. It currently isn't.

If this were to be continued with, it would need:
* Drag image - a snapshot of the actual element(s) being dragged
* Better positioning (currently uses offsetX/offsetY directly as the origin)
* DragOver event that shows a ghost of the target. This is hard; the drag data is not available
  inside DragOver, so it can't see the element to ghost.

*/
const ALLOW_DRAG = false;
//const ALLOW_DRAG = !!voices_available[265796767]; //Hack: Use this feature on my account, for testing. Might be broken as of 20251128 (voices_available is now dynamic).

let clicking_on = null; //If non-null, will have rectangle in clicking_on.actionlink
if (!ALLOW_DRAG) canvas.addEventListener("pointerdown", e => {
	if (e.button) return; //Only left clicks
	e.preventDefault();
	if (e.offsetX >= tray_x) {
		for (let tab of tray_tabs) {
			if (e.offsetY >= tab.y && e.offsetY <= tab.y + tab_height) {
				current_tray = tab.name;
				refactor(); repaint();
			}
		}
		return;
	}
	let el = element_at_position(e.offsetX, e.offsetY, el => el.actionlink);
	if (el && in_rect(e.offsetX - el.x, e.offsetY - el.y, el.actionlink))
		clicking_on = el; //A potential click starts with a mouse down over the link, and never leaves it before mouse up.
	dragging = null;
	el = element_at_position(e.offsetX, e.offsetY, el => !types[el.type].fixed);
	if (!el) return;
	e.target.setPointerCapture(e.pointerId);
	if (el.template || e.ctrlKey) {
		//Clone and spawn. Holding Ctrl allows you to copy any element.
		el = clone_template(el);
		el.fresh = true;
		refactor();
	}
	dragging = el; dragbasex = e.offsetX - el.x; dragbasey = e.offsetY - el.y;
	//Note that the element doesn't lose its parent until you first move the mouse.
});

const ELEMENT_MIME = "application/x-stillebot-command-element";
if (ALLOW_DRAG) {
	canvas.addEventListener("dragstart", e => {
		const el = element_at_position(e.offsetX, e.offsetY, el => !types[el.type].fixed);
		if (!el) return e.preventDefault();
		const data = JSON.stringify(element_to_message(el));
		//Remove the element. We'll create a shadow element in the dragover event.
		make_template(el); //Easiest way to purge it from actives recursively.
		if (el.parent) {
			const childset = el.parent[0][el.parent[1]], idx = el.parent[2];
			childset[idx] = "";
			while (childset[idx - 1] === "" && childset[idx] === "") remove_child(childset, idx);
			if (childset[idx] === "" && childset[idx + 1] === "") remove_child(childset, idx);
			el.parent = null;
		}
		repaint();
		//TODO: Store the base position (e.offsetX - el.x, e.offsetY - el.y) for use in dragover
		e.dataTransfer.setData("application/json", data);
		e.dataTransfer.setData("text/plain", data); //For ease of dropping into text editors
		e.dataTransfer.setData(ELEMENT_MIME, data);
		const TRANSPARENT_IMAGE = "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAAC0lEQVR42mNgAAIAAAUAAen63NgAAAAASUVORK5CYII=";
		e.dataTransfer.setDragImage(IMG({src: TRANSPARENT_IMAGE}), 0, 0);
	});
	canvas.addEventListener("dragover", e => {
		if (e.dataTransfer.types.includes(ELEMENT_MIME)) e.preventDefault(); //Allow drop if it's an element, otherwise don't.
	});
	canvas.addEventListener("drop", e => {
		const msg = JSON.parse(e.dataTransfer.getData(ELEMENT_MIME));
		if (dragging) return;
		dragging = message_to_element(msg, el => {actives.push(el); return el;});
		drop_element(e.offsetX, e.offsetY);
	});
	canvas.draggable = true;
}

function has_parent(child, parent) {
	while (child) {
		if (child === parent) return true;
		if (!child.parent) return false;
		child = child.parent[0];
	}
}

function snap_to_elements(xpos, ypos) {
	for (let el of [...actives, ...specials]) { //TODO: Don't make pointless arrays
		if (el.template || has_parent(el, dragging)) continue;
		const path = element_path(el);
		for (let conn of path.connections || []) {
			if (el[conn.name][conn.index] !== "") continue;
			const snapx = el.x + conn.x, snapy = el.y + conn.y;
			if (((snapx - xpos) ** 2 + (snapy - ypos) ** 2) <= SNAP_RANGE)
				return [snapx, snapy, el, conn]; //First match locks it in. No other snapping done.
		}
	}
	return [xpos, ypos, null, null];
}

canvas.addEventListener("pointermove", e => {
	let cursor = "default";
	if (clicking_on && in_rect(e.offsetX - clicking_on.x, e.offsetY - clicking_on.y, clicking_on.actionlink)) {
		//Still clicking on the same link
		canvas.style.cursor = "pointer";
		return;
	}
	clicking_on = null;
	if (dragging) {
		cursor = "grabbing";
		if (dragging.parent) {
			const childset = dragging.parent[0][dragging.parent[1]], idx = dragging.parent[2];
			childset[idx] = "";
			//If this makes a double empty, remove one of them.
			//This may entail moving other elements up a slot, changing their parent pointers.
			//(OOB array indexing will never return an empty string)
			//Note that it is possible to have three in a row, in which case we'll remove twice.
			while (childset[idx - 1] === "" && childset[idx] === "") remove_child(childset, idx);
			if (childset[idx] === "" && childset[idx + 1] === "") remove_child(childset, idx);
			dragging.parent = null;
		}
		[dragging.x, dragging.y] = snap_to_elements(e.offsetX - dragbasex, e.offsetY - dragbasey);
		repaint();
	}
	else {
		let el = element_at_position(e.offsetX, e.offsetY, el => el.actionlink);
		if (el && in_rect(e.offsetX - el.x, e.offsetY - el.y, el.actionlink)) {
			const type = types[el.type];
			if (!type.actionactive || type.actionactive(el))
				cursor = "pointer";
		}
		else {
			el = element_at_position(e.offsetX, e.offsetY, el => !types[el.type].fixed);
			if (el && e.ctrlKey) cursor = "copy";
			//else if (el) cursor = el.template ? "copy" : "default"; //Changing the cursor emphasizes dragging but obscures double-clicking. Probably a bad tradeoff.
		}
	}
	canvas.style.cursor = cursor;
});

function content_only(arr) {return (arr||[]).filter(el => el);} //Filter out any empty strings or null entries
//Check if two templates are functionally equivalent, based on saveable attributes
function same_template(t1, t2) {
	if (t1 === "" && t2 === "") return true;
	if (t1 === "" || t2 === "") return false;
	if (t1.type !== t2.type) return false;
	const type = types[t1.type];
	if (type.params) for (let p of type.params) if (p.attr) {
		let v1 = t1[p.attr], v2 = t2[p.attr];
		if (Array.isArray(v1) && Array.isArray(v2)) {
			//Compare arrays element-wise
			if (v1.length !== v2.length) return false;
			for (let i = 0; i < v1.length; ++i) if (v1[i] !== v2[i]) return false;
		}
		else if (v1 !== v2) return false;
	}
	for (let attr of type.children || []) {
		const c1 = content_only(t1[attr]), c2 = content_only(t2[attr]);
		if (c1.length !== c2.length) return false;
		for (let i = 0; i < c1.length; ++i)
			if (!same_template(c1[i], c2[i])) return false;
	}
	return true;
}
function is_favourite(el) {
	for (let f of favourites) {
		if (same_template(f, el)) return f;
	}
	return null;
}

canvas.addEventListener("pointerup", e => {
	if (clicking_on) {
		const type = types[clicking_on.type];
		if (type.action) type.action(clicking_on);
		else open_element_properties(clicking_on); //Default action: Same as double-click
		clicking_on = null;
	}
	if (!dragging) return;
	if (dragging.key) {
		e.preventDefault();
		draw_focus_ring = false; //Clicking hides the focus ring. (Or should it simply not show it?)
		set_canvas_focus(dragging);
	}
	e.target.releasePointerCapture(e.pointerId);
	//Recalculate connections only on pointer-up. (Or would it be better to do it on pointer-move?)
	if (dragging.type === "dragflag") {
		//Special: Dragging a flag applies it to the anchor, or discards it. Nothing else.
		//TODO: Show this on pointer-move too
		let x = e.offsetX - dragbasex, y = e.offsetY - dragbasey;
		const anchor = actives[0]; //assert anchor.type =~ "anchor*"
		if (x >= anchor.x - 10 && x <= anchor.x + 220 && y >= anchor.y - 30 &&
				y <= anchor.y + element_path(anchor).totheight + 10) {
			anchor[dragging.attr] = dragging.value;
		}
		dragging = null;
		repaint();
		return;
	}
	drop_element(e.offsetX - dragbasex, e.offsetY - dragbasey);
});

function drop_element(dropx, dropy) {
	let parent, conn;
	[dragging.x, dragging.y, parent, conn] = snap_to_elements(dropx, dropy);
	if (dragging.x > template_x - 100) {
		//Dropping something over the favourites (the top section of templates) will save it as a
		//favourite. Dropping it anywhere else (over templates, over trash, or below the trash)
		//will dump it on the trash. It can be retrieved until reload, otherwise it's gone forever.
		if (dragging.y < tray_y) {
			//Three possibilities.
			//1) A favourite was dropped back onto favs (while still fresh)
			//   - Discard it. It's a duplicate.
			//2) A template was dropped onto favs (while still fresh)
			//   - Save as fav, discard the dragged element.
			//3) A non-fresh element was dropped
			//   - Remove the draggable element and add to favs.
			//They all function the same way, though: remove the Active, add to Favourites,
			//but deduplicate against all other Favourites.
			make_template(dragging);
			if (!is_favourite(dragging)) {favourites.push(dragging); save_favourites();}
			refactor();
			dragging = null; repaint();
			return;
		}
		if (dragging.fresh) {
			//It's been picked up off the template but never dropped. Just discard it.
			make_template(dragging); //Easiest way to purge it from actives recursively.
			refactor();
			dragging = null; repaint();
			return;
		}
		for (let c of element_path(trashcan).connections) {
			if (trashcan.message[c.index] === "") {
				parent = trashcan; conn = c;
				break;
			}
		}
	}
	delete dragging.fresh;
	if (parent) {
		const childset = parent[conn.name];
		childset[conn.index] = dragging;
		dragging.parent = [parent, conn.name, conn.index];
		if (conn.index === childset.length - 1) childset.push(""); //Ensure there's always an empty slot at the end
	}
	dragging = null;
	repaint();
}

function currently_focused_element() {
	const focus = document.activeElement;
	if (!focus.closest("canvas")) return null; //Focus not currently on a canvas fallback element
	const key = focus.getAttribute("key");
	for (const el of actives) if (""+el.key === key) return el;
	return null;
}

function set_canvas_focus(el, visible) {
	if (el.key) canvas.querySelector('[key="' + el.key + '"]').focus({preventScroll: true});
	else console.warn("UNABLE TO SET FOCUS - no key set", el); //TODO: Ensure that this never happens
	if (visible) {
		draw_focus_ring = true;
		repaint();
	}
}

canvas.onkeydown = e => {
	if (e.ctrlKey || e.altKey) return; //For now, no ctrl/alt keystrokes
	switch (e.key) {
		case "ArrowUp": case "ArrowDown": {
			//TODO: If Alt held, move currently selected element in the given direction???
			const focus = currently_focused_element();
			if (!focus) break;
			if (!focus.parent && e.key === "ArrowUp") break;
			//Special case: Down from the anchor goes to its first child.
			let [par, parslot, paridx] = focus.parent || [focus, "message", -1];
			const partype = types[par.type];
			e.preventDefault();
			const dir = e.key === "ArrowDown" ? 1 : -1;
			while (1) {
				paridx += dir;
				if (paridx < 0 || paridx >= par[parslot].length) {
					//Find an adjacent available slot, if any
					const slotidx = partype.children.indexOf(parslot) + dir;
					if (slotidx >= 0 && slotidx < partype.children.length) {
						parslot = partype.children[slotidx];
						if (dir < 0) paridx = par[parslot].length - 1;
						else paridx = 0;
					}
					//When moving up, if we run out of children, go to the parent.
					else if (dir < 0) {set_canvas_focus(par, true); return;}
					else if (par.parent) {
						//When moving down, running out of children means asking the
						//parent for its next child.
						[par, parslot, paridx] = par.parent;
						continue;
					}
					else break; //No more children here, and no parents to query. A noble from the Von Habsburg dynasty takes the throne.
				}
				//Can we select this one?
				const child = par[parslot][paridx];
				if (child) {set_canvas_focus(child, true); return;}
			}
			break;
		}
		case "ArrowRight": { //Move to first child
			const focus = currently_focused_element();
			if (!focus) break;
			const type = types[focus.type];
			if (!type.children) break;
			e.preventDefault();
			//Is it worth remembering where we previously were, and returning, rather than
			//always going to the first child?
			//For now, just find the first non-blank child.
			for (let attr of type.children) {
				for (let child of focus[attr]) {
					if (child) {set_canvas_focus(child, true); return;}
				}
			}
			break;
		}
		case "ArrowLeft": { //Move to parent
			const focus = currently_focused_element();
			if (focus && focus.parent) {e.preventDefault(); set_canvas_focus(focus.parent[0], true);}
			break;
		}
		case 'Enter': {
			const focusel = currently_focused_element();
			if (focusel) open_element_properties(focusel);
			e.preventDefault();
			break;
		}
		case 'i': case 'I': {
			//Insert an element at the current position
			const focus = currently_focused_element();
			if (focus && focus.parent) {
				const childset = focus.parent[0][focus.parent[1]];
				const el = {type: "text", message: ""};
				actives.push(el);
				childset.splice(focus.parent[2], 0, el);
				for (let i = focus.parent[2]; i < childset.length; ++i)
					if (childset[i]) childset[i].parent = [focus.parent[0], focus.parent[1], i];
				repaint(); //Force all elements to have their corresponding fallbacks
				set_canvas_focus(el); //Select the new element
				repaint(); //And now paint it with the correct focus ring.
				open_element_properties(el);
			}
			e.preventDefault();
			break;
		}
		case 'q': case 'w': case 'e': case 'r': case 't': case 'y': case 'u': case 'o': case 'p':
		case 'Q': case 'W': case 'E': case 'R': case 'T': case 'Y': case 'U': case 'O': case 'P': {
			e.preventDefault();
			const hotkey = e.key.toLowerCase();
			var appendme = trays[current_tray].find(el => el.hotkey === hotkey);
			if (!appendme) break;
			//Fall through
		}
		case 'a': case 'A': {
			//Append an element to the end of the first child slot of this element, if
			//there is one; otherwise at the end of the child slot of the parent.
			const focus = currently_focused_element();
			if (!focus) break;
			e.preventDefault();
			let parent = focus.parent;
			const childslots = types[focus.type].children;
			if (childslots) {
				//Append to the first child, if there is one; otherwise append a sibling.
				parent = [focus, childslots[e.shiftKey && childslots.length > 1 ? 1 : 0], 0];
			}
			const childset = parent[0][parent[1]];
			//If you press a/A, append a simple text message (initially blank); if you
			//press the hotkey for a tray entry, insert that template here.
			const el = appendme ? clone_template(appendme) : {type: "text", message: ""};
			if (!appendme) actives.push(el);
			//Assume there will always be an empty string at the end, and insert there
			el.parent = [parent[0], parent[1], childset.length - 1];
			childset[childset.length - 1] = el;
			childset.push(""); //And reinstate the trailing empty.
			repaint(); //Force all elements to have their corresponding fallbacks
			set_canvas_focus(el); //Select the new element
			repaint(); //And now paint it with the correct focus ring.
			open_element_properties(el);
			break;
		}
		case '1': case '2': case '3': case '4': case '5': case '6':
		case '7': case '8': case '9': if (e.key <= tray_tabs.length) {
			current_tray = tray_tabs[e.key - 1].name;
			//TODO: Hint to a screenreader that the contents of this tray should be read out
			refactor(); repaint();
			break;
		}
		default: /*console.log("Key!", e);*/ break;
	}
};
document.onkeydown = e => {
	//Pressing Home takes you to the anchor, but only if we don't have a properties dialog open
	if (e.target.closest("dialog") !== canvas.closest("dialog")) return;
	if (!canvas.checkVisibility()) return; //Similarly, if we're on a different tab, don't consume keys.
	if (e.key === "Home") {
		e.preventDefault();
		canvas.firstElementChild.focus();
		draw_focus_ring = true;
		repaint();
	}
	//Similarly, press ? to toggle the legend.
	if (e.key === "?") {
		e.preventDefault();
		const el = DOM("#command_gui_keybinds input");
		if (el) el.checked = !el.checked;
	}
};

on("mousedown", ".insertvar", e => e.preventDefault()); //Prevent buttons from taking focus when clicked
on("click", ".insertvar", e => {
	const mle = e.match.closest(".msgedit").querySelector("textarea");
	mle.setRangeText(e.match.dataset.insertme, mle.selectionStart, mle.selectionEnd, "end");
});

function update_conditional(el) {
	//If you change the type of conditional expression, re-label the parameters.
	//TODO: Migrate at least some of this to use a more general system (see randrot)
	if (propedit.type.startsWith("anchor_")) return; //Trigger anchors are managed differently.
	const labels = {
		string: {expr1: "Expression 1", expr2: "Expression 2", typedesc: "Make a decision - if THIS is THAT, do one thing, otherwise do something else."},
		contains: {expr1: "Needle", expr2: "Haystack", typedesc: "Make a decision - if Needle in Haystack, do one thing, otherwise do something else."},
		regexp: {expr1: "Reg Exp", expr2: "Compare against", typedesc: ["Make a decision - if ", A({href: "/regexp", target: "_blank"}, "regular expression"), " matches, do one thing, otherwise do something else."]},
	}[el.value];
	if (!labels) return;
	el.form.querySelectorAll("label").forEach(el => {
		if (!el.htmlFor.startsWith("value-")) return;
		const lbl = labels[el.htmlFor.slice(6)];
		if (lbl) set_content(el, lbl + ": ");
	});
	set_content("#typedesc", labels.typedesc);
}
on("change", "select#value-conditional", e => update_conditional(e.match));

on("change", "#setprops select", e => {
	//Whenever you change any drop-down, check every attribute's visibility status.
	const type = types[propedit.type];
	const state = retrieve_attrs({}, type.params); //Not necessary if there are no visibility flags but w/e
	if (type.params) for (let param of type.params) {
		if (!param.attr || !param.visible) continue;
		const el = document.getElementById("value-" + param.attr);
		if (el) el.closest("tr").hidden = !param.visible(state);
	}
	//Also update the description if needed.
	const desc = type.typedesc || propedit.desc;
	if (typeof desc === "function") set_content("#typedesc", desc(state));
});

let propedit = null, propedit_type_override = null;
canvas.addEventListener("dblclick", e => {
	e.stopPropagation();
	const el = element_at_position(e.offsetX, e.offsetY);
	if (el) open_element_properties(el);
});
function open_element_properties(el, type_override) {
	propedit = el; propedit_type_override = type_override;
	const type = types[type_override || el.type];
	set_content("#toggle_favourite", FAV_BUTTON_TEXT[is_favourite(el) ? 1 : 0]).disabled = type.fixed;
	const desc = type.typedesc || el.desc;
	set_content("#typedesc", typeof desc === "function" ? desc(el) : desc);
	const cfg = {focus: null};
	set_content("#params", (type.params||[]).map(param => build_element(param, cfg)));
	update_governed_params();

	if (!type_override) set_content("#saveprops", "Close"); //On initial open, say that there are no changes. Type override means there are, in effect, changes.
	DOM("#templateinfo").style.display = el.template && el.type !== "flag" ? "block" : "none";
	const sel = DOM("#value-conditional");
	if (sel) update_conditional(sel);
	DOM("#properties").showModal();
	if (cfg.focus) (cfg.focus.querySelector("[data-editme]") || cfg.focus).focus();
}
on("change", "select#value-builtin", e => open_element_properties(propedit, "builtin_" + e.match.value));
//Encapsulation breach: Allow the classic editor to open up an element's properties
//TODO: Refactor some of this into command_editor.js and then have both call on it.
//This would also allow builtin_validators to be used by tab completion (which is
//also currently in command_editor.js, though it may need to get refactored out to
//a dedicated command_mustard.js, in which case it would import it).
window.open_element_properties = open_element_properties;
window.builtin_validators = builtin_validators;

on("click", "#toggle_favourite", e => {
	if (types[propedit.type].fixed) return;
	const f = is_favourite(propedit);
	if (f) {
		favourites.splice(favourites.indexOf(f), 1);
		set_content("#toggle_favourite", FAV_BUTTON_TEXT[0]);
	}
	else {
		const t = {...propedit, parent: null}; make_template(t);
		favourites.push(t);
		set_content("#toggle_favourite", FAV_BUTTON_TEXT[1]);
	}
	save_favourites();
	refactor(); repaint();
});

on("click", "#clonetemplate", e => {
	if (!propedit.template || propedit.type === "flag") return;
	const parent = actives[0];
	const path = element_path(parent);
	for (let conn of path.connections || []) {
		if (parent[conn.name][conn.index] !== "") continue;
		const childset = parent[conn.name];
		(childset[conn.index] = clone_template(propedit)).parent = [parent, conn.name, conn.index];
		if (conn.index === childset.length - 1) childset.push(""); //Ensure there's always an empty slot at the end
	}
	propedit = propedit_type_override = null;
	e.match.closest("dialog").close();
	repaint();
});

on("input", "#properties [name]", e => set_content("#saveprops", [U("A"), "pply changes"]));

function update_emote_picker(voice) {
	const emav = emotes_available[voice];
	set_content("#emotepicker h3", ["Emotes for ", emav?.voice_name || "..."]);
	replace_content("#emotelist",
		!emav ? "Loading..." :
		emav.error ? emav.error :
		Object.entries(emav.emotes)
			//Sort alphabetically, but put Globals at the end. (There'll only be one, we won't have to compare globals to globals.)
			.sort((a, b) => a[0] === "Globals" ? 1 : b[0] === "Globals" ? -1 : a[0].localeCompare(b[0]))
			.map(([grp, emotes]) => [
				H5(grp),
				DIV({class: "emoteset"}, emotes.map(em => IMG({
					src: emav.template
						.replace("{{id}}", em.id)
						.replace("{{format}}", em.format[em.format.length - 1])
						.replace("{{theme_mode}}", em.theme_mode[0])
						.replace("{{scale}}", em.scale[0]),
					alt: em.name, title: em.name,
				}))),
			]),
	);
}
function find_active_voice(node) {
	while (node) {
		if (node.type === "voice") return node.voice;
		node = node.parent?.[0];
	}
	return ""; //If we never find a Voice node, empty string means "channel default".
}

on("click", ".emotepicker", e => {
	//Scan up for a "Change Voice" node. As soon as we find one, accept it - assume that
	//it's valid, if it isn't, the back end will just reject this.
	const voice = find_active_voice(propedit);
	update_emote_picker(voice);
	if (!emotes_available[voice]) ws_sync.send({cmd: "cmdedit_list_emotes", voice});
	DOM("#emotepicker").dataset.voice = voice; //Not cleared when the dialog is closed, though this might save some processing
	DOM("#emotepicker").showModal();
});
ws_sync.register_callback(function cmdedit_emotes_available(msg) {
	//Build a quick lookup table and cache it.
	const lookup = { };
	if (msg.emotes.emotes) Object.values(msg.emotes.emotes).forEach(grp => grp.forEach(em =>
		lookup[em.name] = msg.emotes.template
			.replace("{{id}}", em.id)
			.replace("{{format}}", em.format[0]) //NOTE: Unlike the emote picker, here we take the first format, which should always be "static"
			.replace("{{theme_mode}}", em.theme_mode[0])
			.replace("{{scale}}", em.scale[0])
	));
	msg.emotes.lookup = lookup;
	//Note that msg.voice is the ID we requested, which might be "", but msg.emotes.voice
	//is the actual ID of the voice. If both are numbers, they will be the same number.
	const want_repaint = emotes_available[msg.voice] === 0;
	emotes_available[msg.voice] = emotes_available[msg.emotes.voice] = msg.emotes;
	if (DOM("#emotepicker").dataset.voice === msg.voice) update_emote_picker(msg.voice); //TODO: Only if emote picker is still open with this voice
	if (want_repaint) repaint();
});

on("click", ".emoteset img", e => {
	const textarea = DOM("#value-message"); //For now, assume that we were invoked from a "message" attribute
	textarea.setRangeText(e.match.title + " ", textarea.selectionEnd, textarea.selectionEnd, "end");
	if (!e.ctrlKey) {DOM("#emotepicker").close(); textarea.focus();}
});

function emotify(text, el) {
	const voice = find_active_voice(el);
	if (!emotes_available[voice]) {
		if (typeof emotes_available[voice] === "undefined") ws_sync.send({cmd: "cmdedit_list_emotes", voice});
		emotes_available[voice] = 0; //Flag that we don't have them, but shouldn't reload
		return text;
	}
	const lookup = emotes_available[voice].lookup;
	//Naive emote detection. There has to be a space either side of the emote name (or start/end of text).
	const ret = [];
	const words = text.split(" ");
	for (let i = 0; i < words.length; ++i) {
		const word = words[i];
		if (lookup[word]) {ret.push({icon: lookup[word]}); continue;}
		if (typeof ret[ret.length - 1] !== "string") //Note that this will be the case when there's nothing in the array
			ret.push(word);
		else
			ret[ret.length - 1] += " " + word;
	}
	return ret;
}

function slashcommands(e) {
	//Note that e is either an event or the input string - in the latter case, we're not in the DOM yet
	const mle = e.match;
	const content = typeof e === "string" ? e : mle.value;
	//Find the cursor. If it's following a slash at the start of a line, grab the first word of that
	//line, and use that as our lookup. Otherwise, show the generic info.
	let desc = "Slash commands are available - type / at start of line";
	const cursor = typeof e === "string" ? e.length : mle[mle.selectionDirection === "backward" ? "selectionStart" : "selectionEnd"];
	const linestart = content.lastIndexOf("\n", cursor - 1);
	const lineend = content.indexOf("\n", cursor);
	const line = content.slice(linestart === -1 ? 0 : linestart + 1, lineend === -1 ? undefined : lineend);
	if (line[0] === "/") {
		//We're on a line that starts with a slash. Does it have a word after it?
		const cmd = /\/([a-z]*)/.exec(line)[1];
		//Is there a command with this exact name? Show its usage info.
		if (window.cmdedit_collections.slash_commands[cmd]) {
			desc = window.cmdedit_collections.slash_commands[cmd].replace(" ->", " -> /" + cmd);
		} else {
			//Are there any commands that start with this? (Including "/" on its own to list all.)
			const cmds = Object.entries(window.cmdedit_collections.slash_commands).filter(e => e[0].startsWith(cmd));
			if (!cmds.length) desc = "No such command /" + cmd;
			else if (cmds.length === 1) desc = "/" + cmds[0][0] + ": " + cmds[0][1].replace(" ->", " -> /" + cmds[0][0]);
			else desc = "Commands: " + cmds.map(e => "/" + e[0]).join(", ")
				+ "\n" + cmds.map(e => "/" + e[0] + ": " + e[1].replace(" ->", " -> /" + e[0])).join("\n");
		}
	}
	if (typeof e === "string") return desc.split("\n").map(l => {
		//No highlighting of the "current" parameter here, but still show params as code.
		const parts = l.split(" -> ");
		if (parts.length < 2) return l;
		return [parts[0], " ->", parts[1].split(" ").map(p => [" ", CODE(p)])];
	});
	const tab = find_tab_completion(mle, 1); //Get tab completions other than slash commands
	//So, which word are we in? Grab the line up to the cursor, and count words in it.
	//1 word means we're in the command itself; 2 means the first parameter, etc. Offset to 0-based.
	const param = content.slice(linestart === -1 ? 0 : linestart + 1, cursor).split(" ").length - 1;
	mle.closest(".msgedit").querySelectorAll(".slashcommands").forEach(el => set_content(el, [
		//TODO: If the current selection is one of the completions, give it class "curparam"
		tab && tab.length && ["Tab complete:", tab.map(t => [" ", CODE(t)]), BR()],
		desc.split("\n").map(l => {
			//If there's a usage arrow, render the parameters atomically.
			const parts = l.split(" -> ");
			if (parts.length >= 2) {
				const params = parts[1].split(" ");
				//If there are more words than parameter markers, assume the last parameter
				//continues onwards (eg "message" or "reason").
				const hlparam = param >= params.length ? params.length - 1 : param;
				l = [
					parts[0], " ->",
					params.map((p, i) => [" ", CODE({class: i === hlparam ? "curparam": ""}, p)]),
				];
			}
			if (el.classList.contains("full")) return P(l);
			return l;
		}),
	]));
}
on("change", ".msgedit textarea", slashcommands);
on("input", ".msgedit textarea", slashcommands);
//What I *really* want instead of these two is a "cursor position changed" event (selectionchanged
//maybe, if it were supported).
on("keyup", ".msgedit textarea", slashcommands);
on("click", ".msgedit textarea", slashcommands);
//Respond to tab presses. If there's a tab completion to be done, don't leave the textarea.
on("keydown", ".msgedit textarea", e => {
	if (e.key === "Tab") {
		if (e.shiftKey || e.ctrlKey || e.metaKey || e.altKey) return;
		e.preventDefault();
		const insertme = find_tab_completion(e.match);
		if (!insertme || !insertme.length) return; //No completions available
		//If there's a common prefix, tab-complete that.
		for (let len = insertme[0].length; len > 0; --len) {
			let pfx = insertme[0].slice(0, len);
			for (let i = 1; i < insertme.length; ++i)
				if (insertme[i].slice(0, len) !== pfx) {pfx = null; break;}
			//Found a common prefix! Use it and stop.
			if (pfx) {e.match.setRangeText(pfx, e.match.selectionStart, e.match.selectionEnd, "end"); return;}
		}
		//No common prefix. If there's selected text and it matches one option, fill in the
		//next; otherwise fill in the first. This allows you to cycle options.
		const sel = e.match.value.slice(e.match.selectionStart, e.match.selectionEnd);
		const idx = insertme.indexOf(sel); //Returns -1 if not found, which is actually perfect for us. But we want to skip the last slot, so, not quite perfect.
		e.match.setRangeText(insertme[idx !== insertme.length - 1 ? idx + 1 : 0], e.match.selectionStart, e.match.selectionEnd, "select");
	}
});

function find_tab_completion(mle, descriptive) {
	const content = mle.value;
	const cursor = mle.selectionStart;
	const linestart = content.lastIndexOf("\n", cursor - 1);
	const line = content.slice(linestart === -1 ? 0 : linestart + 1, cursor); //just what's behind the cursor, not anything after it
	//For actual tab key presses, fill out slash commands; for the descriptions, don't (as they're already described better elsewhere).
	if (!descriptive && line[0] === "/" && !line.includes(' ')) {
		return Object.keys(window.cmdedit_collections.slash_commands).filter(c => c.startsWith(line.slice(1)))
			.map(c => c.slice(line.length - 1) + " ");
	}
	//TODO: Also support $varname$ which will require having a list of known variables
	const m = /\{[^\s{]+$/.exec(line); let word = m && m[0];
	if (word) {
		if (word[word.length - 1] === "}") return; //No available completions once you've finished the entire name.
		const parts = word.split(".");
		let prov = mle.provided_vars;
		let suffix = "";
		if (parts.length > 1) {
			//You've already put in at least "{somevar." and so the only variable we can pull up is {somevar}
			//(which might be an array or record).
			prov = provision_type(prov[parts[0] + "}"] || "");
			if (typeof prov !== "object") return; //Bad var name or atomic var, no completions possible.
			parts.shift();
			word = parts.pop(); suffix = "}";
			for (let part of parts) {
				//For intermediate parts, step through, checking the validity along the way.
				if (Array.isArray(prov)) {
					if (/^[0-9]+$/.exec(part)) prov = provision_type(prov[0]);
					else return; //Only numerics allowed for arrays
				} else prov = provision_type(prov[part] || "");
				if (typeof prov !== "object") return; //Intermediates should always bring us to another array or record.
			}
			//For the final part, we may have partial or no information.
			if (Array.isArray(prov)) {
				//Suggest 0, 1, and 2, since we can't know the actual size of the array
				if (word === "") {
					if (descriptive) return ["0}", "1.", "2.", "..."];
					else return ["0}", "1.", "2."];
				}
				if (word === "0") return ["}"]; //{some_array.0 ==> {some_array.0} for the length
				return ["."]; //If you've already filled out part of an index, all we can suggest is the dot.
			}
		}
		//You've put in "{someva" and we can fill out the rest of a variable name eg "{somevar}".
		//If that variable is an array or record, don't close the brace.
		const vars = [];
		Object.entries(prov).forEach(([v, t]) => {
			if (v === "\0" || !v.startsWith(word)) return;
			v += suffix; //When we're deep inside a nested collection, add the closing brace that is otherwise part of the vars provided
			//provision_type() will return a string for an atomic value, or
			//an array or mapping for an array or record. The latter two both
			//have a typeof "object" and both should leave the brace unclosed
			//and suggest adding another part to it.
			if (typeof provision_type(t) === "object") v = v.slice(0, -1) + "."; //(Is there a better way to replace the last character in a string?)
			vars.push(descriptive ? v : v.slice(word.length));
		});
		return vars;
	}
}

function retrieve_attrs(dest, params) {
	for (let param of params) if (param.attr) {
		const val = param.attr !== "builtin" && document.getElementById("value-" + param.attr);
		if (val) {
			const values = param.values || default_handlers;
			let value = values.retrieve_value ? values.retrieve_value(val, dest) : val.value;
			//Validate based on the type, to prevent junk data from hanging around until save.
			//Ultimately the server will validate, but it's ugly to let it sit around wrong.
			if (values.normalize) value = values.normalize(value);
			//Special case: builtin_param could be a single string, or could start an array.
			//We expect to hit builtin_param before any others, so that will replace with
			//a one-element array; then builtin_param1 etc will be slotted in.
			const m = /^(builtin_param)([0-9]*)$/.exec(param.attr); //Currently restricted to builtin_param, could expand that (but be aware that expr1/expr2 are not done like this)
			if (!m) dest[param.attr] = value;
			else {
				if (m[2] === "") dest[m[1]] = [value]; //Arrayify even if there are no others.
				else dest[m[1]][m[2]] = value; //TODO: If we've (somehow) skipped over any, fill them with empty strings.
			}
			//If this is a builtin governor, see if we have subsequent elements to retrieve too.
			//They will have their own attribute names and will generally continue the builtin_param
			//array immediately after the element we just added.
			const opt = val.querySelector(":checked"); //If the selector is not simply the type of the value, a drop-down can specify it as a data attribute.
			if (opt && opt.dataset.selector) value = opt.dataset.selector;
			const subs = val.subsequent_params?.[value];
			if (subs) retrieve_attrs(dest, subs);
		}
	}
	return dest;
}

on("submit", "#setprops", e => {
	//Hack: This actually changes the type of the element.
	const newtype = document.getElementById("value-builtin");
	if (newtype && newtype.value) propedit.type = "builtin_" + newtype.value;
	const type = types[propedit.type];
	if (!propedit.template && type.params) retrieve_attrs(propedit, type.params);
	if (propedit._onsave) propedit._onsave(); //Pseudo-elements from the classic editor need to push data elsewhere
	propedit = propedit_type_override = null;
	e.match.closest("dialog").close();
	repaint();
});

function element_to_message(el) {
	if (el === "") return "";
	const ret = { };
	const type = types[el.type];
	if (type.children) for (let attr of type.children) {
		ret[attr] = el[attr].filter(e => e !== "").map(element_to_message);
	}
	if (type.params) type.params.forEach(p => p.attr && (ret[p.attr] = typeof p.values === "string" ? p.values : el[p.attr])); //VERIFY: Should be copying unnecessarily but with no consequence
	return ret;
}

function matches(param, msg) {
	//See if the value is compatible with this parameter's definition of values.
	let val = msg[param.attr];
	const m = /^(builtin_param)([0-9]*)$/.exec(param.attr);
	if (m && Array.isArray(msg[m[1]])) val = msg[m[1]][m[2] || 0];
	switch (typeof param.values) {
		case "object": if (param.values.validate) return param.values.validate(val);
		//If there's no validator function, it must be an array.
		if (param.values.length === 3 && typeof param.values[0] === "number") {
			const num = parseFloat(val || 0);
			const [min, max, step] = param.values;
			return num >= min && min <= max && !((num - min) % step);
		} else return param.values.includes(val);
		case "undefined": return typeof val === "string" || typeof val === "undefined";
		case "string": return param.values === val;
		default: return false;
	}
}

function apply_params(el, msg) {
	for (let param of types[el.type].params || []) if (param.attr) {
		//TODO: If builtin_param is an array and the first element has a fixed value, this
		//will break. That's not currently possible with the way things are, but it would
		//be nice to support that, as it'd allow draggables that fix a keyword parameter,
		//and then allow other parameters to be configurable.
		if (typeof param.values !== "string") el[param.attr] = msg[param.attr];
		//else assert msg[param.attr] === param.values
		delete msg[param.attr];
	}
}

function message_to_element(msg, new_elem, array_ok) {
	if (msg === "" || typeof msg === "undefined") return "";
	if (typeof msg === "string") return new_elem({type: "text", message: msg.replace("##CHANNEL##", ws_group.slice(1))});
	if (Array.isArray(msg)) switch (msg.length) {
		case 0: return ""; //Empty array is an empty message
		case 1: return message_to_element(msg[0], new_elem, array_ok);
		default: {
			if (array_ok) return msg.map(el => message_to_element(el, new_elem));
			const group = new_elem({type: "group", message: []}); //Create the group itself before its children, so they're in the convenient order
			msg = msg.map(el => message_to_element(el, new_elem));
			msg.forEach((e, i) => typeof e === "object" && (e.parent = [group, "message", i]));
			group.message = ensure_blank(msg);
			return group;
		}
	}
	if (msg.dest && msg.dest.includes(" ") && !msg.target) {
		//Legacy mode: dest is eg "/set varname" and target is unset
		const words = msg.dest.split(" ");
		msg.dest = words.shift(); msg.target = words.join(" ");
	}
	for (let typename in types) {
		const type = types[typename];
		if (!type.fixed && type.params && type.params.every(p => !p.attr || matches(p, msg))) {
			const el = new_elem({type: typename});
			apply_params(el, msg);
			if (type.children) for (let attr of type.children) {
				if (attr === "message") el[attr] = ensure_blank(arrayify(message_to_element(msg, new_elem, true)));
				else el[attr] = ensure_blank(arrayify(msg[attr]).map(el => message_to_element(el, new_elem)));
				el[attr].forEach((e, i) => typeof e === "object" && (e.parent = [el, attr, i]));
			}
			return el;
		}
	}
	if (msg.message !== undefined) return message_to_element(msg.message, new_elem, array_ok);
	return new_elem({type: "text", message: "Shouldn't happen"});
}

export function gui_load_message(cmd_basis, msg) {
	actives.splice(1); //Truncate
	msg = JSON.parse(JSON.stringify(msg)); //Deep disconnect from the original, allowing mutation
	if (typeof msg === "string" || Array.isArray(msg)) msg = {message: msg};
	//Copy in attributes from the basis object where applicable, or from the message itself
	const typename = cmd_basis.type || actives[0].type;
	actives[0].type = typename;
	const type = types[typename];
	if (type.params) for (let p of type.params) if (p.attr) {
		if (p.attr in cmd_basis) actives[0][p.attr] = cmd_basis[p.attr];
		else if (!flags[p.attr]) { //Flags will be handled below, don't redo the work
			actives[0][p.attr] = msg[p.attr];
			delete msg[p.attr];
		}
	}
	//Copy cmd_basis._shortdesc --> anchor.shortdesc (TODO: Use _shortdesc on both sides?)
	for (let attr in cmd_basis) if (attr[0] === '_') actives[0][attr.slice(1)] = cmd_basis[attr];
	if (msg.action) {
		msg.destcfg = msg.action;
		delete msg.action;
	}
	for (let attr in flags) {
		actives[0][attr] = msg[attr] || "";
		delete msg[attr];
	}
	actives[0].message = ensure_blank(arrayify(message_to_element(msg, el => {actives.push(el); return el;}, true)));
	actives[0].message.forEach((e, i) => typeof e === "object" && (e.parent = [actives[0], "message", i]));
	//Any retained trash is still active. Not radioactive, fortunately; just active.
	trashcan.message.forEach(e => typeof e === "object" && actives.push(e));
	refactor(); repaint();
}

export function gui_save_message() {
	//Starting at the anchor, recursively calculate an echoable message which will create
	//the desired effect.
	const anchor = actives[0]; //assert anchor.type =~ "anchor*"
	const msg = element_to_message(anchor);
	for (let param of types[anchor.type].params || []) if (param.attr)
		msg[param.attr] = typeof param.values === "string" ? param.values : anchor[param.attr];
	for (let attr in flags) {
		const flag = flags[attr][anchor[attr]];
		if (flag && anchor[attr] !== "") msg[attr] = anchor[attr];
	}
	return msg;
}
