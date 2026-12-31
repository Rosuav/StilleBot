import {lindt, replace_content, DOM} from "https://rosuav.github.io/choc/factory.js";
const {A, B, DIV, FIELDSET, IMG, LEGEND, LI, OPTION, P, SELECT, SPAN, STYLE, TIME, UL} = lindt; //autoimport

//TODO: Sorting
//Let CathyCat_TV know when it's done-ish, she's excited for it!

const state = {games: { }};

//Identify all the things that are relevant to filtering and sorting.
//Each one has an internal ID, a display name, and a fetcher function that gets ID and name for
//a particular clip. Note that the ID may require slugification or similar to ensure it can be
//used in a CSS class. NOTE: Always return strings; others will be coerced to string in some
//contexts, but will be assumed to already be strings.
const MONTH_NAMES = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
const filterable = [
	["clipper", "Clipper", clip => [clip.creator_id, clip.creator_name]],
	["year", "Year", clip => [clip.created_at.slice(0, 4), clip.created_at.slice(0, 4)]],
	["month", "Month", clip => [clip.created_at.slice(5, 7), MONTH_NAMES[clip.created_at.slice(5, 7) - 1]]],
	["category", "Category", clip => [clip.game_id, state.games[clip.game_id]?.name || "Unknown"]],
];

const filters = Object.fromEntries(filterable.map(fil => [fil[0], ""]));

function GAMETILE(gameid) {
	const game = state.games[gameid];
	if (!game || !game.box_art_url) return null; //Or should it get a placeholder?
	return DIV({class: "img"}, A({href: "raidfinder?categories=" + encodeURIComponent(game.name)},
		IMG({src: game.box_art_url.replace("{width}", "40").replace("{height}", "54")}),
	));
}

//Build a list of CSS classes representing a clip's filterable attributes
//For each filterable, there will be two attributes, eg "clipper clipper-49497888".
//If an attribute is being filtered for, hide everything with that attribute that doesn't
//also have (one of) the specific one(s) being shown.
function filterclasses(clip) {
	return filterable.map(([fil]) => fil + " " + fil + "-" + clip[fil]).join(" ");
}

function render_clips() {
	const counts = { }, allcounts = { };
	for (let clip of state.clips) {
		const visible = { }; //Is this clip visible, based on each filter's rule?
		let exclusions = 0;
		for (let fil of filterable) {
			const key = fil[0], attr = fil[2](clip);
			clip[key] = attr[0];
			if (!counts[key]) counts[key] = { };
			if (!counts[key][attr[0]]) counts[key][attr[0]] = [0, 0, attr[1]];
			counts[key][attr[0]][1] += 1;
			visible[key] = filters[key] === "" || filters[key] === attr[0];
			if (!visible[key]) ++exclusions;
		}
		//Second pass: Check if this clip would be visible based on *all but* that filter.
		for (let fil of filterable) {
			const key = fil[0], attr = clip[key];
			switch (exclusions) {
				case 1: //Only one filter excludes this. If it's THIS filter, count it.
					if (visible[key]) break;
				case 0: //Nothing's filtering this out, so it definitely is visible.
					counts[key][attr][0] += 1;
					if (!allcounts[key]) allcounts[key] = 1;
					else allcounts[key] += 1;
				default: break; //Two or more? It's not visible even if you change this one.
			}
		}
		clip.visible = exclusions === 0;
	}
	//If there are a Mercurial thundering lot of clips, do our own filtering (in addition to the CSS, which
	//should then do nothing), and cap it at 500 displayed clips. The filter drop-downs will show accurate
	//clip counts, and the total number (and number matching filters) will be shown at the bottom too.
	let clips = state.clips;
	if (clips.length > 500) clips = clips.filter(c => c.visible);
	replace_content("#display", [
		STYLE(Object.entries(filters).map(([fil, val]) => val === "" ? "" : `.${fil}:not(.${fil}-${val}){display:none}`).join(" ")),
		P([
			state.clips.length && filterable.map(([id, name]) => FIELDSET([
				LEGEND("Filter by " + name),
				SELECT({name: id, class: "filter", value: filters[id]}, [
					OPTION({value: ""}, "All (" + allcounts[id] + ")"),
					Object.entries(counts[id])
						.sort((a, b) => b[1][1] - a[1][1]) //Sort the most common ones to the top. TODO: Should this be skipped for Year?
						.map(([key, [countvis, counttot, lbl]]) => OPTION({value: key, disabled: countvis === 0}, `${lbl} (${countvis}/${counttot})`))
				]),
			])),
			state.loading && SPAN({style: "border: 1px solid rebeccapurple; background: aliceblue; display: inline-block; margin-left: 2em; padding: 4px 8px;"}, "Loading..."),
		]),
		DIV({class: "streamtiles"}, clips.slice(0, 500).map(clip => DIV({key: clip.id, class: filterclasses(clip)}, [
			A({href: clip.url, target: "_blank"}, IMG({
				src: clip.thumbnail_url,
				style: "width: 320px", //Clip thumbnails are larger than we need
			})),
			DIV({className: "inforow"}, [
				//TODO: Put a marker if clip.is_featured
				//TODO: Clip duration somewhere
				UL([
					LI({className: "cliptitle"}, clip.title),
					LI(B(state.games[clip.game_id]?.name)),
					LI([clip.creator_name, " on ", TIME({datetime: clip.created_at}, new Date(clip.created_at).toLocaleDateString())]),
					LI(clip.view_count + " views"),
				]),
				GAMETILE(clip.game_id),
			]),
		]))),
		state.clips.length > 500 && P({class: "clips-truncated"}, [
			"Not all clips shown - out of " + state.clips.length + " clips, " + clips.length + " match filters, max 500 shown",
		]),
	]);
}

export function render(data) {
	Object.assign(state, data);
	render_clips();
}

on("change", "select.filter", e => {
	filters[e.match.name] = e.match.value;
	render_clips();
});
