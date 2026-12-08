// Sobe o agente (LanhouseBridge_Agent) quando o HUD tático abre:
// vale para missão nova e para save carregado no meio da missão.
class UIScreenListener_LanhouseBridge extends UIScreenListener;

event OnInit(UIScreen Screen)
{
	local LanhouseBridge_Agent Agent;

	foreach Screen.AllActors(class'LanhouseBridge_Agent', Agent)
		return;

	Agent = Screen.Spawn(class'LanhouseBridge_Agent');
	Agent.Init();
}

defaultproperties
{
	ScreenClass=class'UITacticalHUD'
}
