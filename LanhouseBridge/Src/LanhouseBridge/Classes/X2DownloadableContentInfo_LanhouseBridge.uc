// lanhouse: ponte entre o XCOM 2 (LWOTC) e o Game Agent Ruby.
class X2DownloadableContentInfo_LanhouseBridge extends X2DownloadableContentInfo;

static event OnLoadedSavedGame() {}
static event InstallNewCampaign(XComGameState StartState) {}
