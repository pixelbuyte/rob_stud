--!strict
-- Partner looks belong to the same species, purchase, health and bond.
local Styles = {}
Styles.partner = { Cairn = "CairnDusk", Aerie = "AerieStorm" } :: { [string]: string }
Styles.names = { Cairn = "Summit", CairnDusk = "Dusk", Aerie = "Cloud", AerieStorm = "Storm" } :: { [string]: string }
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
		and (look == species or look == Styles.partner[species])
end
function Styles.resolve(species: string, look: any): string
	return if Styles.allowed(species, look) then look else species
end
return Styles
