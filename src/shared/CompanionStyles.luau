--!strict
-- Partner looks belong to the same species, purchase, health and bond.
local Styles = {}
Styles.partner = { Cairn = "CairnDusk", Aerie = "AerieStorm" } :: { [string]: string }
Styles.names = { Cairn = "Summit", CairnDusk = "Dusk", Aerie = "Cloud", AerieStorm = "Storm" } :: { [string]: string }
Styles.variants = {
	Cairn={"Cairn","CairnDusk","CairnFrost","CairnVolt"},
	Aerie={"Aerie","AerieStorm"},
} :: {[string]:{string}}
Styles.names.CairnFrost="Frost"
Styles.names.CairnVolt="Volt"
Styles.skills={
	CairnFrost={"Ice Mark","Siphon","Shatter"},
	CairnVolt={"Arc Link","Overdrive","Discharge"},
} :: {[string]:{string}}
function Styles.nextLook(id:string,selected:string?):string
	local list=Styles.variants[id]
	if not list then return id end
	local current=table.find(list,selected or id) or 1
	return list[current%#list+1]
end
function Styles.counter(id:string,selected:string):string
	local list=Styles.variants[id] or {id}
	return string.format("STYLE   %d / %d",table.find(list,selected) or 1,#list)
end
function Styles.summary(look:string):string?
	local s=Styles.skills[look]
	if s then return "1 "..s[1].."   /   2 "..s[2].."   /   3 "..s[3] end
	return nil
end
Styles.scenes =
	{ Cairn = { "Relay", "Rivals", "Perch" }, Aerie = { "Rings", "Impact" }, Buoy = { "Survey" }, Brineback = { "Surge" } } :: { [string]: { string } }
Styles.captions = {
	Relay = "SKY RELAY",
	Rivals = "RIDGELINE DUEL",
	Perch = "TRUCE AT DAWN",
	Rings = "TWIN HALOS",
	Impact = "THUNDERFALL",
	Survey = "ECHO SCAN",
	Surge = "CRYSTAL BREAK",
} :: { [string]: string }
Styles.duration = 9.6
Styles.revealInterval = 15
function Styles.allowed(species: string, look: any): boolean
	return Styles.scenes[species] ~= nil
		and typeof(look) == "string"
		and (look == species or (Styles.variants[species] ~= nil and table.find(Styles.variants[species],look) ~= nil))
end
function Styles.resolve(species: string, look: any): string
	return if Styles.allowed(species, look) then look else species
end
return Styles
