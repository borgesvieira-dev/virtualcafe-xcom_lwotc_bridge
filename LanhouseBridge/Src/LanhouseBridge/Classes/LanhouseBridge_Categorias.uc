// Tabela pacote de objetos do jogo -> categoria genérica (Config/XComLanhouseCategorias.ini).
// Gerada a partir dos pacotes (.upk) do jogo instalado.
class LanhouseBridge_Categorias extends Object config(LanhouseCategorias);

struct PacoteCategoria
{
	var string Nome;   // nome do pacote em minúsculas, sem o sufixo _SF
	var int Cat;
};

var config array<PacoteCategoria> Pacotes;

// 0 quando o pacote não está na tabela
static function int DoPacote(string Pacote)
{
	local int i;

	if (Pacote == "")
		return 0;
	i = default.Pacotes.Find('Nome', Pacote);
	if (i == INDEX_NONE)
		return 0;
	return default.Pacotes[i].Cat;
}

static function int Total()
{
	return default.Pacotes.Length;
}
