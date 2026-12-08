// Sincroniza a missão com o Game Agent Ruby a cada 1 s:
// envia o estado tático (só quando o histórico muda) e executa o comando que vier na resposta.
// Protocolo descrito em docs/protocolo-mod.md.
class LanhouseBridge_Agent extends Actor;

var string AgentHost;
var int AgentPort;

var private bool bBusy;
var private bool bConnected;
var private int LastSentHistoryIndex;
var private int Seq;
var private string PendingResult;   // objeto JSON com o resultado do último comando, enviado na próxima sync

const MAX_MOVE_OPTIONS = 60;        // tiles de cobertura enviados por soldado

// confirmação de tela com atraso
var private int DelayedCommandId;
var private string DelayedScreen;

// exportação do mapa (grade de tiles), feita aos poucos para não travar o jogo
var private bool bBuildingMap;
var private int MapRow;
var private string MapRows;

// exportação dos voxels (grade 3D completa do jogo), depois da grade 2D
var private bool bBuildingVoxels;
var private int VoxelRow;
var private string VoxelRows;
var private Actor LastOccupier;     // cache: objetos grandes ocupam vários tiles seguidos
var private int LastCategory;
var private array<TTile> UnitTiles;      // onde há unidades (vivas ou corpos) no momento da exportação
var private array<string> UnknownNames; // nomes sem categoria, registrados no log para ajustar a classificação

function Init()
{
	LastSentHistoryIndex = -1;
	SetTimer(1.0, true, nameof(Sync));
	`log("agente iniciado | servidor=" $ AgentHost $ ":" $ AgentPort
		$ " | categorias por pacote=" $ class'LanhouseBridge_Categorias'.static.Total(), true, 'LanhouseBridge');
}

function Sync()
{
	local LanhouseBridge_Http Req;
	local int HistoryIndex;
	local string Body;

	if (bBusy)
		return;

	HistoryIndex = `XCOMHISTORY.GetCurrentHistoryIndex();
	Seq++;
	Body = "{\"seq\":" $ Seq $ ",\"history_index\":" $ HistoryIndex
		$ ",\"xcom_turn\":" $ JsonBool(IsXComTurn()) $ "," $ ScreenJson()
		$ ",\"map_key\":\"" $ Esc(MapKey()) $ "\"";
	if (HistoryIndex != LastSentHistoryIndex || PendingResult != "")
		Body $= "," $ BuildState();
	else
		Body $= ",\"unchanged\":true";
	if (PendingResult != "")
		Body $= ",\"result\":" $ PendingResult;
	Body $= "}";

	bBusy = true;
	Req = Spawn(class'LanhouseBridge_Http');
	Req.OnComplete = OnSyncComplete;
	Req.Post(AgentHost, AgentPort, "/api/mod/sync", Body);
	LastSentHistoryIndex = HistoryIndex;
}

function OnSyncComplete(LanhouseBridge_Http Req, int Code, string ResponseBody)
{
	bBusy = false;

	if (Code != 200)
	{
		if (bConnected)
			`log("agente: conexao perdida", true, 'LanhouseBridge');
		bConnected = false;
		LastSentHistoryIndex = -1;  // reenviar o estado completo quando voltar
		return;
	}
	if (!bConnected)
		`log("agente: conectado", true, 'LanhouseBridge');
	bConnected = true;
	PendingResult = "";
	HandleCommand(ResponseBody);
}

// ---------- estado ----------

function string BuildState()
{
	local XGPlayer HumanPlayer;
	local array<XComGameState_Unit> Units;
	local XComGameState_Unit UnitState, EnemyState;
	local array<StateObjectReference> Visible, AllVisible;
	local StateObjectReference Ref;
	local XComTacticalController TacticalController;
	local string S, UnitsJson, EnemiesJson;

	HumanPlayer = XGBattle_SP(`BATTLE).GetHumanPlayer();
	TacticalController = XComTacticalController(GetALocalPlayerController());

	HumanPlayer.GetPlayableUnits(Units, true);
	foreach Units(UnitState)
	{
		if (UnitsJson != "")
			UnitsJson $= ",";
		UnitsJson $= UnitJson(UnitState, true);

		class'X2TacticalVisibilityHelpers'.static.GetAllVisibleEnemyUnitsForUnit(UnitState.ObjectID, Visible);
		foreach Visible(Ref)
			if (AllVisible.Find('ObjectID', Ref.ObjectID) == INDEX_NONE)
				AllVisible.AddItem(Ref);
	}

	foreach AllVisible(Ref)
	{
		EnemyState = XComGameState_Unit(`XCOMHISTORY.GetGameStateForObjectID(Ref.ObjectID));
		if (EnemyState == none || !EnemyState.IsAlive())
			continue;
		if (EnemiesJson != "")
			EnemiesJson $= ",";
		EnemiesJson $= UnitJson(EnemyState, false);
	}

	S = "\"active_unit_id\":" $ (TacticalController != none ? TacticalController.GetActiveUnitStateRef().ObjectID : 0);
	S $= ",\"units\":[" $ UnitsJson $ "],\"enemies\":[" $ EnemiesJson $ "]";
	return S;
}

function string UnitJson(XComGameState_Unit UnitState, bool bWithActions)
{
	local TTile T;
	local string S;

	T = UnitState.TileLocation;
	S = "{\"id\":" $ UnitState.ObjectID
		$ ",\"name\":\"" $ Esc(UnitState.GetFullName()) $ "\""
		$ ",\"template\":\"" $ UnitState.GetMyTemplateName() $ "\""
		$ ",\"hp\":" $ int(UnitState.GetCurrentStat(eStat_HP))
		$ ",\"hp_max\":" $ int(UnitState.GetMaxStat(eStat_HP))
		$ ",\"ap\":" $ UnitState.NumAllActionPoints()
		$ ",\"tile\":[" $ T.X $ "," $ T.Y $ "," $ T.Z $ "]";
	if (bWithActions)
	{
		S $= ",\"actions\":[" $ ActionsJson(UnitState) $ "]";
		if (UnitState.NumAllActionPoints() > 0)
			S $= ",\"moves\":[" $ MovesJson(UnitState) $ "]";
	}
	return S $ "}";
}

function string ActionsJson(XComGameState_Unit UnitState)
{
	local GameRulesCache_Unit UnitCache;
	local AvailableAction Action;
	local AvailableTarget Target;
	local XComGameState_Ability AbilityState;
	local string S, TargetsJson, HitJson;

	if (!`TACTICALRULES.GetGameRulesCache_Unit(UnitState.GetReference(), UnitCache))
		return "";

	foreach UnitCache.AvailableActions(Action)
	{
		if (Action.AvailableCode != 'AA_Success' || !Action.bInputTriggered)
			continue;
		AbilityState = XComGameState_Ability(`XCOMHISTORY.GetGameStateForObjectID(Action.AbilityObjectRef.ObjectID));
		if (AbilityState == none)
			continue;

		TargetsJson = "";
		HitJson = "";
		foreach Action.AvailableTargets(Target)
		{
			if (TargetsJson != "")
			{
				TargetsJson $= ",";
				HitJson $= ",";
			}
			TargetsJson $= Target.PrimaryTarget.ObjectID;
			// chance de acerto (0-100); -1 para alvo em si mesmo
			if (Target.PrimaryTarget.ObjectID == UnitState.ObjectID)
				HitJson $= "-1";
			else
				HitJson $= class'XComGameState_Ability'.static.LookupShotBreakdown(UnitState.GetReference(), Target.PrimaryTarget, AbilityState.GetReference());
		}

		if (S != "")
			S $= ",";
		S $= "{\"ability\":\"" $ AbilityState.GetMyTemplateName() $ "\",\"targets\":[" $ TargetsJson $ "],\"hit\":[" $ HitJson $ "]";
		if (IsLocationAbility(AbilityState))
			// alcance e raio em tiles (1 tile = 1,5 m = 96 unidades)
			S $= ",\"aim\":\"location\",\"range\":" $ (AbilityState.GetAbilityCursorRangeMeters() < 0 ? -1.0 : AbilityState.GetAbilityCursorRangeMeters() / 1.5)
				$ ",\"radius\":" $ (AbilityState.GetAbilityRadius() / 96.0);
		S $= "}";
	}
	return S;
}

// Tiles de cobertura alcançáveis: [x, y, z, custo, cobertura] (cobertura 2 = alta, 1 = baixa).
function string MovesJson(XComGameState_Unit UnitState)
{
	local XGUnit Unit;
	local XComWorldData World;
	local XComCoverPoint Cover;
	local Vector Dest;
	local TTile T;
	local string S;
	local int Count, Level;

	Unit = XGUnit(UnitState.GetVisualizer());
	if (Unit == none || Unit.m_kReachableTilesCache == none)
		return "";
	World = `XWORLD;
	Unit.m_kReachableTilesCache.UpdateTileCacheIfNeeded();

	foreach Unit.m_kReachableTilesCache.CoverDestinations(Dest)
	{
		T = World.GetTileCoordinatesFromPosition(Dest);
		Level = 0;
		if (World.GetCoverPointAtFloor(Dest, Cover))
			Level = (Cover.Flags & 0xF0) == (Cover.Flags & 0x0F) << 4 ? 1 : 2;  // todos os lados com cobertura são baixos -> 1
		if (S != "")
			S $= ",";
		S $= "[" $ T.X $ "," $ T.Y $ "," $ T.Z $ "," $ int(Unit.m_kReachableTilesCache.GetPathCostToTile(T)) $ "," $ Level $ "]";
		if (++Count >= MAX_MOVE_OPTIONS)
			break;
	}
	return S;
}

// ---------- comandos ----------

function HandleCommand(string ResponseBody)
{
	local JsonObject Json;
	local int CommandId, Expected;
	local string CommandType, Reason;

	if (InStr(ResponseBody, "need_map") != INDEX_NONE)
		StartMapExport();
	if (InStr(ResponseBody, "need_state") != INDEX_NONE)
		LastSentHistoryIndex = -1; // agente reiniciado: manda o estado completo na próxima sync
	if (InStr(ResponseBody, "command_id") == INDEX_NONE)
		return;
	Json = class'JsonObject'.static.DecodeJson(ResponseBody);
	if (Json == none)
		return;

	CommandId = Json.GetIntValue("command_id");
	CommandType = Json.GetStringValue("type");
	Expected = Json.GetIntValue("expected_history_index");

	if (Expected > 0 && Expected != `XCOMHISTORY.GetCurrentHistoryIndex())
		Reason = "stale_state";
	else if (CommandType == "ability" && Json.GetStringValue("x") != "")
		Reason = ExecuteAbilityAtLocation(Json.GetIntValue("unit_id"), name(Json.GetStringValue("ability")),
			Json.GetFloatValue("x"), Json.GetFloatValue("y"), Json.GetFloatValue("z"));
	else if (CommandType == "ability")
		Reason = ExecuteAbility(Json.GetIntValue("unit_id"), name(Json.GetStringValue("ability")), Json.GetIntValue("target_id"));
	else if (CommandType == "move")
		Reason = ExecuteMove(Json.GetIntValue("unit_id"), Json.GetIntValue("x"), Json.GetIntValue("y"), Json.GetIntValue("z"));
	else if (CommandType == "end_turn")
		Reason = ExecuteEndTurn();
	else if (CommandType == "confirm_screen" && Json.GetFloatValue("delay") > 0)
	{
		// confirma depois de N segundos; o resultado vai quando executar
		DelayedCommandId = CommandId;
		DelayedScreen = Json.GetStringValue("screen");
		SetTimer(Json.GetFloatValue("delay"), false, nameof(DoDelayedConfirm));
		`log("comando " $ CommandId $ " (confirm_screen " $ DelayedScreen $ ") agendado em " $ Json.GetFloatValue("delay") $ " s", true, 'LanhouseBridge');
		return;
	}
	else if (CommandType == "confirm_screen")
		Reason = ConfirmScreen(Json.GetStringValue("screen"));
	else
		Reason = "unknown_type";

	`log("comando " $ CommandId $ " (" $ CommandType $ " " $ Json.GetStringValue("ability") $ ") -> " $ (Reason == "" ? "ok" : Reason), true, 'LanhouseBridge');
	PendingResult = "{\"command_id\":" $ CommandId $ ",\"ok\":" $ JsonBool(Reason == "") $ ",\"reason\":\"" $ Reason $ "\"}";
}

function string ExecuteAbility(int UnitId, name AbilityName, int TargetId)
{
	local StateObjectReference UnitRef;
	local GameRulesCache_Unit UnitCache;
	local AvailableAction Action;
	local XComGameState_Ability AbilityState;
	local int i;

	if (!IsXComTurn())
		return "not_xcom_turn";

	UnitRef.ObjectID = UnitId;
	if (!`TACTICALRULES.GetGameRulesCache_Unit(UnitRef, UnitCache))
		return "unit_not_found";

	foreach UnitCache.AvailableActions(Action)
	{
		AbilityState = XComGameState_Ability(`XCOMHISTORY.GetGameStateForObjectID(Action.AbilityObjectRef.ObjectID));
		if (AbilityState == none || AbilityState.GetMyTemplateName() != AbilityName)
			continue;
		if (Action.AvailableCode != 'AA_Success')
			return "unavailable:" $ Action.AvailableCode;

		if (Action.AvailableTargets.Length == 0)
			return class'XComGameStateContext_Ability'.static.ActivateAbility(Action, -1) ? "" : "activate_failed";

		for (i = 0; i < Action.AvailableTargets.Length; i++)
			if (TargetId == 0 || Action.AvailableTargets[i].PrimaryTarget.ObjectID == TargetId)
				return class'XComGameStateContext_Ability'.static.ActivateAbility(Action, i) ? "" : "activate_failed";

		return "invalid_target";
	}
	return "ability_not_found";
}

static function bool IsLocationAbility(XComGameState_Ability AbilityState)
{
	local X2AbilityTemplate Template;

	Template = AbilityState.GetMyTemplate();
	return Template != none && Template.AbilityTargetStyle != none && Template.AbilityTargetStyle.IsA('X2AbilityTarget_Cursor');
}

// Habilidade mirada num ponto livre (granada, foguete, lança-chamas...), como o cursor do jogo:
// x/y em tiles com fração (o tile 10 vai de 10.0 a 11.0), z = andar do tile.
function string ExecuteAbilityAtLocation(int UnitId, name AbilityName, float X, float Y, float Z)
{
	local XComWorldData World;
	local XComGameState_Unit UnitState;
	local StateObjectReference UnitRef;
	local GameRulesCache_Unit UnitCache;
	local AvailableAction Action;
	local AvailableTarget Target;
	local XComGameState_Ability AbilityState;
	local array<Vector> Locations;
	local Vector Pos, UnitPos;
	local TTile T;
	local float RangeMeters;

	if (!IsXComTurn())
		return "not_xcom_turn";
	World = `XWORLD;
	UnitState = XComGameState_Unit(`XCOMHISTORY.GetGameStateForObjectID(UnitId));
	if (UnitState == none)
		return "unit_not_found";

	T.X = int(X);
	T.Y = int(Y);
	T.Z = int(Z);
	Pos = World.GetPositionFromTileCoordinates(T);
	Pos.X += (X - T.X - 0.5) * 96.0;
	Pos.Y += (Y - T.Y - 0.5) * 96.0;
	Pos.Z = World.GetFloorZForPosition(Pos, true);

	UnitRef.ObjectID = UnitId;
	if (!`TACTICALRULES.GetGameRulesCache_Unit(UnitRef, UnitCache))
		return "unit_not_found";
	foreach UnitCache.AvailableActions(Action)
	{
		AbilityState = XComGameState_Ability(`XCOMHISTORY.GetGameStateForObjectID(Action.AbilityObjectRef.ObjectID));
		if (AbilityState == none || AbilityState.GetMyTemplateName() != AbilityName)
			continue;
		if (Action.AvailableCode != 'AA_Success')
			return "unavailable:" $ Action.AvailableCode;
		if (!IsLocationAbility(AbilityState))
			return "not_a_location_ability";

		RangeMeters = AbilityState.GetAbilityCursorRangeMeters();
		UnitPos = World.GetPositionFromTileCoordinates(UnitState.TileLocation);
		if (RangeMeters > 0 && VSize2D(Pos - UnitPos) > `METERSTOUNITS(RangeMeters))
			return "out_of_range";

		// igual ao X2TargetingMethod do jogo: quem fica no raio vira alvo adicional
		AbilityState.GatherAdditionalAbilityTargetsForLocation(Pos, Target);
		Action.AvailableTargets.Length = 0;
		Action.AvailableTargets.AddItem(Target);
		Locations.AddItem(Pos);
		return class'XComGameStateContext_Ability'.static.ActivateAbility(Action, 0, Locations) ? "" : "activate_failed";
	}
	return "ability_not_found";
}

// Mesmo caminho do clique do jogador: XComTacticalController.GameStateMoveUnitSingle
// (também move o Gremlin acoplado). O custo de AP é decidido pelo jogo (andar ou correr).
function string ExecuteMove(int UnitId, int X, int Y, int Z)
{
	local XComGameState_Unit UnitState;
	local XGUnit Unit;
	local XComTacticalController TacticalController;
	local array<TTile> Path;
	local TTile Dest;

	if (!IsXComTurn())
		return "not_xcom_turn";
	UnitState = XComGameState_Unit(`XCOMHISTORY.GetGameStateForObjectID(UnitId));
	Unit = UnitState != none ? XGUnit(UnitState.GetVisualizer()) : none;
	TacticalController = XComTacticalController(GetALocalPlayerController());
	if (Unit == none || TacticalController == none)
		return "unit_not_found";
	if (UnitState.NumAllActionPoints() == 0)
		return "no_action_points";

	Dest.X = X;
	Dest.Y = Y;
	Dest.Z = Z;
	Unit.m_kReachableTilesCache.UpdateTileCacheIfNeeded();
	if (!Unit.m_kReachableTilesCache.IsTileReachable(Dest))
		return "unreachable";
	if (!Unit.m_kReachableTilesCache.BuildPathToTile(Dest, Path) || Path.Length < 2)
		return "no_path";

	return TacticalController.GameStateMoveUnitSingle(Unit, Path) ? "" : "move_failed";
}

function string ExecuteEndTurn()
{
	local XComTacticalController TacticalController;

	if (!IsXComTurn())
		return "not_xcom_turn";
	TacticalController = XComTacticalController(GetALocalPlayerController());
	if (TacticalController == none)
		return "no_controller";
	TacticalController.PerformEndTurn(ePlayerEndTurnType_PlayerInput);
	return "";
}

function bool IsXComTurn()
{
	return `TACTICALRULES.GetCachedUnitActionPlayerRef().ObjectID == XGBattle_SP(`BATTLE).GetHumanPlayer().ObjectID;
}

// ---------- telas (popups) ----------

// Tela que recebe o input agora: a primeira da pilha (de cima para baixo) que não seja
// um overlay sem input (InputState None, ex.: UISpecialMissionHUD).
// "blocking" = essa tela não é o HUD tático.
function UIScreen TopScreen()
{
	local XComPresentationLayer Pres;
	local UIScreen Screen;

	Pres = `PRES;
	if (Pres == none || Pres.ScreenStack == none)
		return none;
	foreach Pres.ScreenStack.Screens(Screen)
		if (Screen != none && Screen.InputState != eInputState_None)
			return Screen;
	return none;
}

function string ScreenJson()
{
	local UIScreen Screen;

	Screen = TopScreen();
	if (Screen == none)
		return "\"screen\":\"\",\"blocking\":false";
	return "\"screen\":\"" $ Screen.Class.Name $ "\",\"blocking\":" $ JsonBool(UITacticalHUD(Screen) == none);
}

// Fecha a tela do topo apertando Enter, só se ainda for a tela esperada.
function string ConfirmScreen(string Expected)
{
	local UIScreen Screen;

	Screen = TopScreen();
	if (Screen == none)
		return "no_screen";
	if (string(Screen.Class.Name) != Expected)
		return "screen_changed:" $ Screen.Class.Name;
	if (UITacticalHUD(Screen) != none)
		return "not_a_popup";
	if (!Screen.OnUnrealCommand(class'UIUtilities_Input'.const.FXS_KEY_ENTER, class'UIUtilities_Input'.const.FXS_ACTION_RELEASE))
		return "not_handled";
	return "";
}

function DoDelayedConfirm()
{
	local string Reason;

	Reason = ConfirmScreen(DelayedScreen);
	`log("comando " $ DelayedCommandId $ " (confirm_screen " $ DelayedScreen $ ") -> " $ (Reason == "" ? "ok" : Reason), true, 'LanhouseBridge');
	PendingResult = "{\"command_id\":" $ DelayedCommandId $ ",\"ok\":" $ JsonBool(Reason == "") $ ",\"reason\":\"" $ Reason $ "\"}";
}

// ---------- mapa ----------

// Identifica a missão: o agente pede a grade (need_map) quando não tem esta chave.
function string MapKey()
{
	local XComGameState_BattleData BattleData;

	BattleData = XComGameState_BattleData(`XCOMHISTORY.GetSingleGameStateObjectForClass(class'XComGameState_BattleData', true));
	if (BattleData == none)
		return "";
	return BattleData.MapData.PlotMapName $ "#" $ BattleData.ObjectID;
}

function StartMapExport()
{
	if (bBuildingMap)
		return;
	bBuildingMap = true;
	MapRow = 0;
	MapRows = "";
	`log("mapa: exportando " $ `XWORLD.NumX $ "x" $ `XWORLD.NumY $ "x" $ `XWORLD.NumZ, true, 'LanhouseBridge');
	SetTimer(0.05, true, nameof(MapExportStep));
}

// 2 linhas por passo. Cada tile = 4 dígitos hex: [piso] [cobertura]
//   piso: 0 = sem piso; senão (z do piso + 1), com o bit 0x80 se dá para ficar nele
//   cobertura: flags COVER_* do jogo (N,S,L,O = 1,2,4,8; versões baixas = 16,32,64,128)
function MapExportStep()
{
	local XComWorldData World;
	local LanhouseBridge_Http Req;
	local string Row;
	local int X, N;

	World = `XWORLD;
	for (N = 0; N < 2 && MapRow < World.NumY; N++)
	{
		Row = "";
		for (X = 0; X < World.NumX; X++)
			Row $= TileCode(World, X, MapRow);
		if (MapRows != "")
			MapRows $= ",";
		MapRows $= "\"" $ Row $ "\"";
		MapRow++;
	}
	if (MapRow < World.NumY)
		return;

	ClearTimer(nameof(MapExportStep));
	Req = Spawn(class'LanhouseBridge_Http');
	Req.OnComplete = OnMapSent;
	Req.Post(AgentHost, AgentPort, "/api/mod/map", "{\"map_key\":\"" $ Esc(MapKey()) $ "\",\"num_x\":" $ World.NumX
		$ ",\"num_y\":" $ World.NumY $ ",\"num_z\":" $ World.NumZ $ ",\"rows\":[" $ MapRows $ "]}");
	MapRows = "";
}

function OnMapSent(LanhouseBridge_Http Req, int Code, string ResponseBody)
{
	bBuildingMap = false;
	`log("mapa: enviado (http " $ Code $ ")", true, 'LanhouseBridge');
	StartVoxelExport();
}

// ---------- voxels: a grade 3D como o jogo a enxerga ----------
// Uma linha Y por passo (NumX * NumZ chamadas de GetTileData). Saída: voxels[y * num_z + z] = linha em X,
// com repetições comprimidas: "cccc" ou "cccc*N." (N tiles iguais). Formato em docs/protocolo-mod.md.
function StartVoxelExport()
{
	local XComGameState_Unit Unit;

	if (bBuildingVoxels)
		return;
	// unidades não são cenário: os tiles onde estão não podem virar blocos no site
	UnitTiles.Length = 0;
	foreach `XCOMHISTORY.IterateByClassType(class'XComGameState_Unit', Unit)
		if (!Unit.bRemovedFromPlay)
			UnitTiles.AddItem(Unit.TileLocation);
	bBuildingVoxels = true;
	VoxelRow = 0;
	VoxelRows = "";
	LastOccupier = none;
	`log("voxels: exportando", true, 'LanhouseBridge');
	SetTimer(0.05, true, nameof(VoxelExportStep));
}

function VoxelExportStep()
{
	local XComWorldData World;
	local LanhouseBridge_Http Req;
	local int Z;

	World = `XWORLD;
	if (VoxelRow < World.NumY)
	{
		for (Z = 0; Z < World.NumZ; Z++)
		{
			if (VoxelRows != "")
				VoxelRows $= ",";
			VoxelRows $= "\"" $ VoxelLine(World, VoxelRow, Z) $ "\"";
		}
		VoxelRow++;
		return;
	}

	ClearTimer(nameof(VoxelExportStep));
	Req = Spawn(class'LanhouseBridge_Http');
	Req.OnComplete = OnVoxelsSent;
	Req.Post(AgentHost, AgentPort, "/api/mod/voxels", "{\"map_key\":\"" $ Esc(MapKey()) $ "\",\"version\":1,\"num_x\":" $ World.NumX
		$ ",\"num_y\":" $ World.NumY $ ",\"num_z\":" $ World.NumZ $ ",\"voxels\":[" $ VoxelRows $ "]}");
	`log("voxels: enviando " $ Len(VoxelRows) $ " caracteres", true, 'LanhouseBridge');
	VoxelRows = "";
}

function OnVoxelsSent(LanhouseBridge_Http Req, int Code, string ResponseBody)
{
	bBuildingVoxels = false;
	LastOccupier = none;
	`log("voxels: enviados (http " $ Code $ ")", true, 'LanhouseBridge');
}

function string VoxelLine(XComWorldData World, int Y, int Z)
{
	local TTile T;
	local string Line, Code, Prev;
	local int X, Run;

	Prev = "";
	T.Y = Y;
	T.Z = Z;
	for (X = 0; X < World.NumX; X++)
	{
		T.X = X;
		Code = VoxelCode(World, T);
		if (Code == Prev)
		{
			Run++;
			continue;
		}
		Line $= RunText(Prev, Run);
		Prev = Code;
		Run = 1;
	}
	return Line $ RunText(Prev, Run);
}

static function string RunText(string Code, int Run)
{
	if (Run <= 0)
		return "";
	if (Run == 1)
		return Code;
	return Code $ "*" $ Run $ ".";
}

// 4 hex: [estado][paredes + categoria]
//   estado: 1 piso, 2 rampa, 4 ocupado, 8 ocupado em parte, 16 água, 32 bloqueia caminho, 64 laje (bloqueia visão para baixo), 128 dá para parar
//   paredes (bloqueiam a visão): 1 N (Y-), 2 S (Y+), 4 L (X+), 8 O (X-); categoria do objeto no nibble alto
function string VoxelCode(XComWorldData World, const out TTile T)
{
	local TileData Data;
	local int F, St, Walls, Best, Cat, i;

	World.GetTileData(T, Data);
	F = Data.StaticFlags;
	if ((F & 8192) != 0) St = St | 1;          // TileDataIsFloorTile
	if ((F & 16384) != 0) St = St | 2;         // TileDataIsRampTile
	if ((F & 32768) != 0) St = St | 4;         // TileDataOccupied
	if ((F & 65536) != 0) St = St | 8;         // TileDataOccupiedPartial
	if ((F & 67108864) != 0) St = St | 16;     // TileDataIsWaterTile
	if ((F & 131072) != 0) St = St | 32;       // TileDataPathBlocking
	if ((F & 2048) != 0) St = St | 64;         // TileDataBlocksVisibilityZNeg
	if ((F & 2097152) != 0) St = St | 128;     // TileDataCanEndMoveOnTile
	if ((F & 512) != 0) Walls = Walls | 1;           // BlocksVisibilityYNeg
	if ((F & 1024) != 0) Walls = Walls | 2;          // BlocksVisibilityYPos
	if ((F & 256) != 0) Walls = Walls | 4;           // BlocksVisibilityXPos
	if ((F & 128) != 0) Walls = Walls | 8;           // BlocksVisibilityXNeg
	// categoria do ocupante mais específico (o primeiro costuma ser a placa de chão ou de terreno);
	// unidades (Pawn) não contam
	Best = -1;
	for (i = 0; i < Data.TileOccupiers.Length; i++)
	{
		if (Data.TileOccupiers[i] == none || Pawn(Data.TileOccupiers[i]) != none || XGUnit(Data.TileOccupiers[i]) != none)
			continue;
		Cat = OccupierCategory(Data.TileOccupiers[i]);
		if (Best < 0 || ((Best == 9 || Best == 15) && Cat != 9 && Cat != 15))
			Best = Cat;
	}
	if (Data.TileOccupiers.Length > 0 && Best < 0)
		St = St & 243; // só unidades ocupando: não é obstáculo
	if ((St & 12) != 0)
		for (i = 0; i < UnitTiles.Length; i++)
			if (UnitTiles[i].X == T.X && UnitTiles[i].Y == T.Y && T.Z >= UnitTiles[i].Z && T.Z <= UnitTiles[i].Z + 2)
				St = St & 243;
	if (Best > 0)
		Walls = Walls | (Best << 4);
	return Hex2(St) $ Hex2(Walls);
}

// Categoria genérica do objeto que ocupa o tile (o site não recebe nomes internos do jogo):
// 0 nada, 1 vegetação, 2 rocha, 3 veículo, 4 cerca, 5 parede/prédio, 6 caixa/móvel, 7 porta, 8 janela,
// 9 terreno, 10 tecnologia, 11 entulho, 15 outro
// Ordem: palavra-chave no nome do objeto (depois do 1º ponto) -> tabela pelo pacote (antes do 1º ponto,
// Config/XComLanhouseCategorias.ini) -> objeto fraturado = prédio -> 15.
function int OccupierCategory(Actor A)
{
	local string N, Objs, Part;
	local array<string> Parts, Pkgs;
	local int i, Dot;

	if (A == none)
		return 0;
	if (A == LastOccupier)
		return LastCategory;
	LastOccupier = A;
	N = Locs(OccupierName(A));
	// N = "[frac ][arquétipo ]malha", cada caminho no formato pacote.grupo.objeto
	ParseStringIntoArray(N, Parts, " ", true);
	for (i = 0; i < Parts.Length; i++)
	{
		Part = Parts[i];
		if (Part == "frac")
			continue;
		Dot = InStr(Part, ".");
		if (Dot == INDEX_NONE)
		{
			Objs $= " " $ Part;
			continue;
		}
		Pkgs.AddItem(Left(Part, Dot));
		Objs $= " " $ Mid(Part, Dot + 1);
	}
	LastCategory = KeywordCategory(Objs);
	for (i = 0; LastCategory == 0 && i < Pkgs.Length; i++)
		LastCategory = class'LanhouseBridge_Categorias'.static.DoPacote(Pkgs[i]);
	if (LastCategory == 0 && FracturedStaticMeshActor(A) != none)
		LastCategory = 5;
	if (LastCategory == 0)
		LastCategory = 15;
	if (LastCategory == 15 && UnknownNames.Length < 80 && UnknownNames.Find(N) == INDEX_NONE)
	{
		UnknownNames.AddItem(N);
		`log("voxels: sem categoria: " $ N, true, 'LanhouseBridge');
	}
	return LastCategory;
}

// 0 quando nenhuma palavra-chave casa
static function int KeywordCategory(string N)
{
	if (N == "")
		return 0;
	if (HasAny(N, "door"))
		return 7;
	if (HasAny(N, "window|glass"))
		return 8;
	if (HasAny(N, "tree|bush|shrub|foliage|plant|hedge|grass|stump|fern|palm|vine|flower|reed|log_"))
		return 1;
	if (HasAny(N, "rock|boulder|cliff|stone|statue|plateau|platbolton"))
		return 2;
	if (HasAny(N, "car_|_car|truck|van_|_van|vehicle|bus_|sedan|jeep|bike|tank_|wreck|skyranger|wing|trailer|semi|suv|tire"))
		return 3;
	if (HasAny(N, "fence|rail|barrier|barricade|sandbag|guard|post|pole"))
		return 4;
	if (HasAny(N, "crate|box|barrel|container|dumpster|table|desk|counter|shelf|cabinet|couch|sofa|chair|bed_|locker|bench|planter|vase|urn"))
		return 6;
	if (HasAny(N, "debris|rubble|trash|junk|pile"))
		return 11;
	if (HasAny(N, "alien|advent|console|computer|terminal|machine|generator|pod_|server|tech"))
		return 10;
	if (HasAny(N, "terrain|landscape|ground|dirt|mud|roadplate|road"))
		return 9;
	if (HasAny(N, "wall|build|frac|pillar|column|brick|concrete|facade|roof|floor|stair|beam|struct"))
		return 5;
	return 0;
}

static function string OccupierName(Actor A)
{
	local string N;

	if (StaticMeshActor(A) != none && StaticMeshActor(A).StaticMeshComponent != none && StaticMeshActor(A).StaticMeshComponent.StaticMesh != none)
		N = PathName(StaticMeshActor(A).StaticMeshComponent.StaticMesh);
	if (FracturedStaticMeshActor(A) != none)
		N = "frac " $ PathName(A.ObjectArchetype);
	if (A.ObjectArchetype != none && InStr(PathName(A.ObjectArchetype), "Default__") == INDEX_NONE)
		N = PathName(A.ObjectArchetype) $ " " $ N;
	if (N == "")
		N = string(A.Class.Name);
	return N;
}

static function bool HasAny(string S, string Words)
{
	local array<string> List;
	local int i;

	ParseStringIntoArray(Words, List, "|", true);
	for (i = 0; i < List.Length; i++)
		if (InStr(S, List[i]) != INDEX_NONE)
			return true;
	return false;
}

static function string TileCode(XComWorldData World, int X, int Y)
{
	local TTile T;
	local XComCoverPoint Cover;
	local int Floor, Flags;

	T.X = X;
	T.Y = Y;
	T.Z = World.NumZ - 1;
	T.Z = World.GetFloorTileZ(T, true);
	if (World.IsFloorTile(T))
	{
		Floor = (T.Z + 1) & 0x7F;
		if (World.IsFloorTileAndValidDestination(T))
			Floor = Floor | 0x80;
		if (World.GetCoverPointAtFloor(World.GetPositionFromTileCoordinates(T), Cover))
			Flags = Cover.Flags & 0xFF;
	}
	return Hex2(Floor) $ Hex2(Flags);
}

static function string Hex2(int V)
{
	return Mid("0123456789abcdef", (V >> 4) & 0xF, 1) $ Mid("0123456789abcdef", V & 0xF, 1);
}

// ---------- utilidades ----------

static function string JsonBool(bool B)
{
	return B ? "true" : "false";
}

static function string Esc(string S)
{
	S = Repl(S, "\\", "\\\\");
	S = Repl(S, "\"", "\\\"");
	return S;
}

defaultproperties
{
	AgentHost="127.0.0.1"
	AgentPort=7777
}
