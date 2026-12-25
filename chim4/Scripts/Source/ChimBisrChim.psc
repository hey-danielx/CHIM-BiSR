ScriptName ChimBisrChim Hidden
{CHIM hygiene bridge for Bathing in Skyrim - Renewed. Player and followers.
Called by CHIM (load_script, Take_Bath action) and by the mzinBathePlayerAlias override through mzinCHIM.}

String Function PluginId() Global
	Return "chim-bisr"
EndFunction

String Function DirtEvent() Global
	Return "plugin.chim-bisr.dirt_changed"
EndFunction

Float Function CommentCooldown() Global
	Return 90.0
EndFunction

; True when CHIM is loaded and the chim-bisr server plugin is enabled. The SKSE check comes first, so CHIM_API is
; never called when CHIM is missing.
Bool Function IsChimReady() Global
	If SKSE.GetPluginVersion("CHIM") <= 0 || CHIM_API.GetApiVersion() < 1
		Return False
	EndIf
	Return CHIM_API.IsPluginEnabled(PluginId(), "")
EndFunction

Bool Function IsBiSRRunning() Global
	If Game.GetModByName("Bathing in Skyrim.esp") == 255
		Return False
	EndIf
	Return mzinAPI.GetModState() != 0.0
EndFunction

; Called by chim.dll after every game load and new game while the plugin is enabled (plugin.json "load_script").
; CHIM is ready here, so this is the first scan of the load. It first resends each dirty follower's unchanged tier,
; with no comment: a tier sent before CHIM registered that follower was never stored, and the scan only sends changes.
Function OnChimGameLoaded() Global
	mzinBatheQuest bathe = mzinAPI.GetBatheQuest()
	If bathe && IsBiSRRunning() && IsChimReady()
		Actor[] followers = PO3_SKSEFunctions.GetPlayerFollowers()
		If followers
			Int i = 0
			While i < followers.Length
				Actor follower = followers[i]
				If follower && !follower.IsDead()
					Int tier = StorageUtil.GetIntValue(follower, "ChimBisr_DirtTier", -1)
					Float percent = GetDirtPercent(follower)
					String actorName = GetActorName(follower)
					If tier > 0 && actorName != "" && GetDirtTier(bathe, percent) == tier
						SendDirt(follower, actorName, tier, percent, False)
					EndIf
				EndIf
				i += 1
			EndWhile
		EndIf
	EndIf
	ScanHygiene(bathe, Game.GetPlayer())
EndFunction

; Called by chim.dll for the Take_Bath action (plugin.json actions.Take_Bath.game.script).
Function OnChimAction(String requestId, String asAction, Actor akActor, ObjectReference akTarget, Float value, String argsJson) Global
	If asAction != "Take_Bath"
		CHIM_API.CompleteRequest(requestId, "skipped", "unknown action")
		Return
	EndIf
	TryBatheActor(mzinAPI.GetBatheQuest(), akActor, requestId)
EndFunction

String Function GetActorName(Actor akActor) Global
	If !akActor
		Return ""
	EndIf
	Form baseObj = akActor.GetBaseObject()
	If baseObj
		String actorName = baseObj.GetName()
		If actorName != ""
			Return actorName
		EndIf
	EndIf
	Return akActor.GetDisplayName()
EndFunction

Float Function GetDirtPercent(Actor akActor) Global
	If !akActor
		Return 0.0
	EndIf
	Return StorageUtil.GetFloatValue(akActor, "BiS_Dirtiness")
EndFunction

Float Function ReadThreshold(FormList akList, Int aiIndex, Float afDefault) Global
	If !akList || aiIndex < 0 || aiIndex >= akList.GetSize()
		Return afDefault
	EndIf
	GlobalVariable gv = akList.GetAt(aiIndex) As GlobalVariable
	If !gv
		Return afDefault
	EndIf
	Return gv.GetValue()
EndFunction

; Maps BiSR's dirtiness to its feeling-dirty stages: 0 clean, 1 a bit dirty, 2 quite dirty, 3 filthy.
Int Function GetDirtTier(mzinBatheQuest akQuest, Float afPercent) Global
	Float slightly = 0.60
	Float quite = 0.98
	Float filthy = 1.00

	If akQuest
		FormList thresholds = akQuest.DirtinessThresholdList
		If thresholds
			Int n = thresholds.GetSize()
			Float first = ReadThreshold(thresholds, 0, -1.0)
			If n >= 5 && first >= 0.0 && first <= 0.05
				slightly = ReadThreshold(thresholds, 2, 0.60)
				quite = ReadThreshold(thresholds, 3, 0.98)
				filthy = ReadThreshold(thresholds, 4, 1.00)
			ElseIf n >= 3
				slightly = ReadThreshold(thresholds, 1, 0.60)
				quite = ReadThreshold(thresholds, 2, 0.98)
				filthy = quite
			EndIf
		EndIf
	EndIf

	If afPercent >= filthy
		Return 3
	ElseIf afPercent >= quite && quite < filthy
		Return 2
	ElseIf afPercent >= slightly
		Return 1
	EndIf
	Return 0
EndFunction

String Function DirtLabel(Int aiTier) Global
	If aiTier >= 3
		Return "filthy"
	ElseIf aiTier == 2
		Return "quite dirty"
	ElseIf aiTier == 1
		Return "a bit dirty"
	EndIf
	Return "clean"
EndFunction

Bool Function CommentReady(Actor akActor, String asKey) Global
	If !akActor
		Return False
	EndIf
	Float now = Utility.GetCurrentRealTime()
	Float last = StorageUtil.GetFloatValue(akActor, asKey)
	; Real time restarts with the game, so a time saved later than now is from an earlier session and has expired.
	If last > 0.0 && now >= last && now - last < CommentCooldown()
		Return False
	EndIf
	Return True
EndFunction

; Returns asText with every asChar (a quote or a backslash) escaped for a JSON string.
String Function EscapeJsonChar(String asText, String asChar) Global
	Int at = StringUtil.Find(asText, asChar)
	If at < 0
		Return asText
	EndIf
	String escaped = ""
	While at >= 0
		; Substring treats a length of 0 as "to the end", so a match at the start adds no prefix.
		If at > 0
			escaped += StringUtil.Substring(asText, 0, at)
		EndIf
		escaped += "\\" + asChar
		asText = StringUtil.Substring(asText, at + 1)
		at = StringUtil.Find(asText, asChar)
	EndWhile
	Return escaped + asText
EndFunction

; Escapes backslashes and quotes, so an actor name is safe inside a JSON string. Backslashes go first.
String Function JsonText(String asText) Global
	Return EscapeJsonChar(EscapeJsonChar(asText, "\\"), "\"")
EndFunction

; Sends plugin.chim-bisr.dirt_changed for one actor. The server keeps the tier as the actor's sticky hygiene marker.
Bool Function SendDirt(Actor akActor, String asName, Int aiTier, Float afPercent, Bool abIsPlayer) Global
	String text = asName + " is " + DirtLabel(aiTier) + "."
	If aiTier <= 0
		text = asName + " is clean again."
	EndIf
	text = JsonText(text)
	String isPlayer = "false"
	If abIsPlayer
		isPlayer = "true"
	EndIf
	Actor[] actors = new Actor[1]
	actors[0] = akActor
	String[] roles = new String[1]
	roles[0] = "actor"
	Return CHIM_API.SendContextEvent(DirtEvent(), actors, roles, "{\"text\":\"" + text + "\",\"tier\":" + aiTier + ",\"percent\":" + afPercent + ",\"is_player\":" + isPlayer + "}")
EndFunction

; Asks a follower for one short comment about their own dirt (asAbout "self") or the player's ("player"). The server
; writes the line, or skips it when that comment setting is off.
Bool Function RequestComment(Actor akSpeaker, String asAbout, Int aiTier, String asCooldownKey, String asSetting) Global
	If !akSpeaker || aiTier <= 0 || !CommentReady(akSpeaker, asCooldownKey)
		Return False
	EndIf
	If !CHIM_API.GetPluginSettingBool(PluginId(), asSetting, True)
		Return False
	EndIf
	If !CHIM_API.RequestTurn(akSpeaker, DirtEvent(), "{\"about\":\"" + asAbout + "\",\"tier\":" + aiTier + "}", False)
		Return False
	EndIf
	StorageUtil.SetFloatValue(akSpeaker, asCooldownKey, Utility.GetCurrentRealTime())
	Return True
EndFunction

Bool Function BasinInRange(Actor akActor, String asEditorId, Float afRadius) Global
	If !akActor || asEditorId == ""
		Return False
	EndIf
	Form basin = PO3_SKSEFunctions.GetFormFromEditorID(asEditorId)
	If !basin
		Return False
	EndIf
	ObjectReference[] found = PO3_SKSEFunctions.FindAllReferencesOfType(akActor, basin, afRadius)
	If found
		If found.Length > 0
			Return True
		EndIf
	EndIf
	Return False
EndFunction

Bool Function NearWashBasin(Actor akActor) Global
	If BasinInRange(akActor, "NobleWashBasin01", 1024.0)
		Return True
	ElseIf BasinInRange(akActor, "NobleWashBasin02", 1024.0)
		Return True
	ElseIf BasinInRange(akActor, "CommonWashBasin01", 1024.0)
		Return True
	ElseIf BasinInRange(akActor, "UpperClassWashBasin01", 1024.0)
		Return True
	ElseIf BasinInRange(akActor, "RTWashBasin01", 1024.0)
		Return True
	ElseIf BasinInRange(akActor, "FarmhouseWashBasin01", 1024.0)
		Return True
	EndIf
	Return False
EndFunction

Bool Function TextLooksLikeBath(String asText) Global
	If asText == ""
		Return False
	EndIf
	If StringUtil.Find(asText, "AAAFriendlierBath") >= 0
		Return True
	ElseIf StringUtil.Find(asText, "Bath") >= 0
		Return True
	ElseIf StringUtil.Find(asText, "bath") >= 0
		Return True
	ElseIf StringUtil.Find(asText, "Tub") >= 0
		Return True
	ElseIf StringUtil.Find(asText, "tub") >= 0
		Return True
	EndIf
	Return False
EndFunction

Bool Function InBathCell(Actor akActor) Global
	If !akActor
		Return False
	EndIf
	Cell akCell = akActor.GetParentCell()
	If !akCell
		Return False
	EndIf
	If TextLooksLikeBath(PO3_SKSEFunctions.GetFormEditorID(akCell))
		Return True
	EndIf
	If TextLooksLikeBath(akCell.GetName())
		Return True
	EndIf
	String originMod = PO3_SKSEFunctions.GetFormModName(akCell, False)
	If originMod == "Friendlier Taverns.esp"
		Return True
	EndIf
	Return False
EndFunction

Bool Function AtBathSpot(Actor akActor) Global
	If !akActor
		Return False
	EndIf
	If NearWashBasin(akActor)
		Return True
	EndIf
	Return InBathCell(akActor)
EndFunction

Bool Function CanReachWater(mzinBatheQuest akQuest, Actor akActor) Global
	If !akQuest || !akActor
		Return False
	EndIf
	If akQuest.IsInWater(akActor) || akQuest.IsUnderWaterfall(akActor) || akQuest.IsSubmerged(akActor)
		Return True
	EndIf
	If mzinAPI.IsActorInWater(akActor)
		Return True
	EndIf
	Return AtBathSpot(akActor)
EndFunction

Bool Function StartWash(mzinBatheQuest akQuest, Actor akActor, MiscObject washProp, Bool usedShower) Global
	If !akActor
		Return False
	EndIf
	Int eid = ModEvent.Create("BiS_WashActor")
	If eid
		ModEvent.PushForm(eid, akActor)
		ModEvent.PushForm(eid, washProp)
		ModEvent.PushBool(eid, usedShower)
		ModEvent.PushBool(eid, False)
		ModEvent.PushBool(eid, True)
		ModEvent.PushBool(eid, False)
		ModEvent.Send(eid)
		Return True
	EndIf
	If akQuest
		akQuest.WashActor(akActor, washProp, usedShower, False, True, False)
		Return True
	EndIf
	Return False
EndFunction

; Reads one actor's dirt and tells CHIM when the tier changed. A first clean reading is only remembered, so loading
; a save with clean followers adds no lines. Returns the tier CHIM now knows, or -1 when nothing was sent yet.
Int Function NotifyActorDirt(mzinBatheQuest akQuest, Actor akActor, Bool abIsPlayer, Bool abSpeak) Global
	If !akActor
		Return -1
	EndIf
	String actorName = GetActorName(akActor)
	Int lastTier = StorageUtil.GetIntValue(akActor, "ChimBisr_DirtTier", -1)
	If actorName == ""
		Return lastTier
	EndIf
	Float percent = GetDirtPercent(akActor)
	Int tier = GetDirtTier(akQuest, percent)
	If tier == lastTier
		Return lastTier
	EndIf
	If lastTier == -1 && tier <= 0
		StorageUtil.SetIntValue(akActor, "ChimBisr_DirtTier", 0)
		Return 0
	EndIf
	Debug.Trace("[CHIM-BiSR] dirt " + actorName + " pct=" + (percent as String) + " tier=" + (tier as String))
	If !SendDirt(akActor, actorName, tier, percent, abIsPlayer)
		; Not sent, so the next scan tries again.
		Return lastTier
	EndIf
	StorageUtil.SetIntValue(akActor, "ChimBisr_DirtTier", tier)
	If abSpeak && !abIsPlayer && tier > 0 && tier > lastTier
		RequestComment(akActor, "self", tier, "ChimBisr_OwnCommentTime", "comment_own_dirt")
	EndIf
	Return tier
EndFunction

Function ScanHygiene(mzinBatheQuest akQuest, Actor akPlayer) Global
	If !akQuest || !akPlayer || !IsBiSRRunning() || !IsChimReady()
		Return
	EndIf

	Int lastPlayerTier = StorageUtil.GetIntValue(akPlayer, "ChimBisr_DirtTier", -1)
	Int playerTier = NotifyActorDirt(akQuest, akPlayer, True, False)
	Bool playerGotDirtier = playerTier > 0 && playerTier > lastPlayerTier

	Actor[] followers = PO3_SKSEFunctions.GetPlayerFollowers()
	If !followers
		Return
	EndIf

	Bool spokeAboutPlayer = False
	Int i = 0
	While i < followers.Length
		Actor follower = followers[i]
		If follower && !follower.IsDead()
			NotifyActorDirt(akQuest, follower, False, True)
			If playerGotDirtier && !spokeAboutPlayer
				spokeAboutPlayer = RequestComment(follower, "player", playerTier, "ChimBisr_PlayerCommentTime", "comment_player_dirt")
			EndIf
		EndIf
		i += 1
	EndWhile
EndFunction

; Marks an actor clean after a wash and tells CHIM once.
Function NotifyWashed(Actor akActor) Global
	If !akActor || !IsChimReady()
		Return
	EndIf
	String actorName = GetActorName(akActor)
	; Already clean (0), or never reported (-1): nothing to clear on the server.
	If actorName == "" || StorageUtil.GetIntValue(akActor, "ChimBisr_DirtTier", -1) <= 0
		Return
	EndIf
	If SendDirt(akActor, actorName, 0, 0.0, akActor == Game.GetPlayer())
		StorageUtil.SetIntValue(akActor, "ChimBisr_DirtTier", 0)
	EndIf
EndFunction

; Runs Take_Bath for akActor and answers the CHIM request once.
Function TryBatheActor(mzinBatheQuest akQuest, Actor akActor, String asRequestId) Global
	If !akQuest || !akActor
		Debug.Trace("[CHIM-BiSR] Take_Bath missing actor or BiSR quest")
		CHIM_API.CompleteRequest(asRequestId, "failed", "cannot bathe right now")
		Return
	EndIf
	String npcName = GetActorName(akActor)
	If !IsBiSRRunning()
		CHIM_API.CompleteRequest(asRequestId, "failed", "Bathing in Skyrim is not enabled.")
		Return
	EndIf
	If akActor.IsDead()
		CHIM_API.CompleteRequest(asRequestId, "failed", npcName + " cannot bathe.")
		Return
	EndIf

	MiscObject washProp = akQuest.TryFindWashProp(akActor)
	If !washProp
		Debug.Trace("[CHIM-BiSR] Take_Bath " + npcName + " has no soap or wash rag")
		CHIM_API.CompleteRequest(asRequestId, "failed", npcName + " has no soap or wash rag.")
		Return
	EndIf

	Bool sitting = akActor.GetSitState() != 0
	Bool usedShower = akQuest.IsUnderWaterfall(akActor)
	Bool atBath = AtBathSpot(akActor)
	Debug.Trace("[CHIM-BiSR] Take_Bath " + npcName + " sit=" + (akActor.GetSitState() as String) + " shower=" + (usedShower as Int) + " bathspot=" + (atBath as Int))

	If akQuest.IsRestricted(akActor, None) && !atBath
		Debug.Trace("[CHIM-BiSR] Take_Bath " + npcName + " blocked by BiSR restriction")
		CHIM_API.CompleteRequest(asRequestId, "failed", npcName + " cannot bathe right now.")
		Return
	EndIf
	If !CanReachWater(akQuest, akActor)
		Debug.Trace("[CHIM-BiSR] Take_Bath " + npcName + " has no water, waterfall, basin, or bath")
		CHIM_API.CompleteRequest(asRequestId, "failed", npcName + " needs a river, waterfall, or bath nearby.")
		Return
	EndIf

	Bool ok = False
	If sitting || atBath
		ok = StartWash(akQuest, akActor, washProp, usedShower)
	Else
		ok = akQuest.TryWashActor(akActor, washProp, usedShower, False)
		If !ok
			ok = StartWash(akQuest, akActor, washProp, usedShower)
		EndIf
	EndIf

	If ok
		NotifyWashed(akActor)
		CHIM_API.CompleteRequest(asRequestId, "succeeded", npcName + " washes off the dirt.")
	Else
		CHIM_API.CompleteRequest(asRequestId, "failed", npcName + " could not bathe here.")
	EndIf
EndFunction
