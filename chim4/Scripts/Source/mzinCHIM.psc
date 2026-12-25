ScriptName mzinCHIM Hidden
{CHIM version of the bridge that the patched mzinBathePlayerAlias calls. It forwards to ChimBisrChim.
Install it instead of the CHIM (Legacy) mzinCHIM, never next to it.}

; Every half game hour and on load, from mzinBathePlayerAlias.
Function ScanHygiene(mzinBatheQuest akQuest, Actor akPlayer) Global
	ChimBisrChim.ScanHygiene(akQuest, akPlayer)
EndFunction

; When BiSR finishes washing an actor (BiS_WashActorFinish).
Function NotifyWashed(Actor akActor) Global
	ChimBisrChim.NotifyWashed(akActor)
EndFunction

; CHIM (Legacy) command bus. CHIM runs Take_Bath through ChimBisrChim.OnChimAction instead.
Function HandleCommand(mzinBatheQuest akQuest, String asNpcName, String asCommand, String asParameter) Global
EndFunction

Bool Function DispatchExternalCommand(String asNpcName, String asCommand, String asParameter) Global
	Return False
EndFunction
