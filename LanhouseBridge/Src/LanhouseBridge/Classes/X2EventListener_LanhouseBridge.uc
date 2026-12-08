// Log de depuração no Launch.log (tag "LanhouseBridge"): início de turno e habilidades usadas pela XCOM.
// O estado completo vai para o Game Agent Ruby pelo LanhouseBridge_Agent.
class X2EventListener_LanhouseBridge extends X2EventListener;

static function array<X2DataTemplate> CreateTemplates()
{
	local array<X2DataTemplate> Templates;

	Templates.AddItem(CreateTacticalListener());
	return Templates;
}

static function X2EventListenerTemplate CreateTacticalListener()
{
	local X2EventListenerTemplate Template;

	`CREATE_X2TEMPLATE(class'X2EventListenerTemplate', Template, 'LanhouseBridge_Tactical');

	Template.RegisterInTactical = true;
	Template.AddEvent('OnTacticalBeginPlay', OnTacticalBeginPlay);
	Template.AddEvent('PlayerTurnBegun', OnPlayerTurnBegun);
	Template.AddEvent('AbilityActivated', OnAbilityActivated);

	return Template;
}

static protected function EventListenerReturn OnTacticalBeginPlay(Object EventData, Object EventSource, XComGameState GameState, Name Event, Object CallbackData)
{
	`log("hello world: missao iniciada", true, 'LanhouseBridge');
	return ELR_NoInterrupt;
}

static protected function EventListenerReturn OnPlayerTurnBegun(Object EventData, Object EventSource, XComGameState GameState, Name Event, Object CallbackData)
{
	local XComGameState_Player PlayerState;

	PlayerState = XComGameState_Player(EventData);
	if (PlayerState == none || PlayerState.GetTeam() != eTeam_XCom)
		return ELR_NoInterrupt;

	`log("turno da XCOM iniciado | history_index=" $ `XCOMHISTORY.GetCurrentHistoryIndex(), true, 'LanhouseBridge');

	return ELR_NoInterrupt;
}

static protected function EventListenerReturn OnAbilityActivated(Object EventData, Object EventSource, XComGameState GameState, Name Event, Object CallbackData)
{
	local XComGameState_Ability AbilityState;
	local XComGameState_Unit UnitState;
	local XComGameStateContext_Ability Context;

	AbilityState = XComGameState_Ability(EventData);
	UnitState = XComGameState_Unit(EventSource);
	if (AbilityState == none || UnitState == none || UnitState.GetTeam() != eTeam_XCom)
		return ELR_NoInterrupt;

	// movimentos geram um estado por tile percorrido (interrupções); registrar só o final
	Context = XComGameStateContext_Ability(GameState.GetContext());
	if (Context != none && Context.InterruptionStatus == eInterruptionStatus_Interrupt)
		return ELR_NoInterrupt;

	`log("habilidade usada | unit=" $ UnitState.ObjectID $ " (" $ UnitState.GetFullName() $ ") | ability=" $ AbilityState.GetMyTemplateName(), true, 'LanhouseBridge');
	return ELR_NoInterrupt;
}
