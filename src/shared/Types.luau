--!strict
-- Shared type definitions that cross the client/server boundary.

export type TeamName = "Teal" | "Amber"
export type Side = "West" | "East"
export type Phase = "Waiting" | "PreMatch" | "Active" | "SuddenDeath" | "PostMatch"
export type CoreStateName = "Home" | "Carried" | "Dropped"
export type SwitchId = "Bridge" | "Shutter"
export type SwitchPhase = "Ready" | "Warning" | "Active" | "Restoring" | "Cooldown"
export type HitKind = "Hit" | "Eliminated" | "Switch" | "Shielded"

-- Announce payloads (server -> all clients). `kind` decides which fields are set.
export type AnnounceKind =
	"Score"
	| "CoreTaken"
	| "CoreDropped"
	| "CoreReturned"
	| "SwitchJammed"
	| "MatchStart"
	| "MatchEnd"
	| "SuddenDeath"
	| "Info"

export type Announcement = {
	kind: AnnounceKind,
	team: string?,
	player: string?,
	text: string?,
}

return {}
