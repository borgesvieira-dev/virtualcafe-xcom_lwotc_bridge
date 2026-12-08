// Cliente HTTP mínimo (POST) para o Game Agent Ruby em 127.0.0.1.
// Uma instância por requisição; o servidor responde com "Connection: close"
// e o corpo inteiro é processado em Closed().
class LanhouseBridge_Http extends TcpLink;

var private string Host;
var private int TargetPort;
var private string Path;
var private string Body;
var private string Received;
var private bool bFinished;

delegate OnComplete(LanhouseBridge_Http Req, int Code, string ResponseBody);

function Post(string InHost, int InPort, string InPath, string InBody)
{
	Host = InHost;
	TargetPort = InPort;
	Path = InPath;
	Body = InBody;
	Received = "";
	SetTimer(5.0, false, nameof(OnTimeout));
	Resolve(Host);
}

event Resolved(IpAddr Addr)
{
	Addr.Port = TargetPort;
	BindPort();
	if (!Open(Addr))
		Finish(0, "");
}

event ResolveFailed()
{
	Finish(0, "");
}

event Opened()
{
	local string CRLF;
	local int i;

	CRLF = Chr(13) $ Chr(10);
	SendText("POST " $ Path $ " HTTP/1.1" $ CRLF
		$ "Host: " $ Host $ CRLF
		$ "Content-Type: application/json" $ CRLF
		$ "Content-Length: " $ Len(Body) $ CRLF
		$ "Connection: close" $ CRLF $ CRLF);

	// envia em pedaços para não depender do limite interno do SendText
	for (i = 0; i < Len(Body); i += 1000)
		SendText(Mid(Body, i, 1000));
}

event ReceivedText(string Text)
{
	Received $= Text;
}

event Closed()
{
	local string CRLF;
	local int Sep;

	CRLF = Chr(13) $ Chr(10);
	Sep = InStr(Received, CRLF $ CRLF);
	if (Left(Received, 5) != "HTTP/" || Sep == INDEX_NONE)
		Finish(0, "");
	else
		Finish(int(Mid(Received, 9, 3)), Mid(Received, Sep + 4));
}

function OnTimeout()
{
	if (!bFinished)
	{
		Close();
		Finish(0, "");
	}
}

private function Finish(int Code, string ResponseBody)
{
	if (bFinished)
		return;
	bFinished = true;
	ClearTimer(nameof(OnTimeout));
	if (OnComplete != none)
		OnComplete(self, Code, ResponseBody);
	Destroy();
}

defaultproperties
{
	LinkMode=MODE_Text
	ReceiveMode=RMODE_Event
}
