#!/usr/bin/env bash
# Compila o mod LanhouseBridge no Linux, sem VM e sem ModBuddy: roda o compilador do SDK
# (XComGame.com make) pelo Proton e instala o resultado na pasta de mods do XCOM 2 WOTC.
#
# Uso (na raiz do repositório do mod): tools/compilar-mod.sh [--sem-instalar]
# Variáveis opcionais: STEAM_DIR, PROTON (caminho do executável "proton").
set -euo pipefail

MOD=LanhouseBridge
RAIZ="$(cd "$(dirname "$0")/.." && pwd)"   # raiz do repositório do mod
FONTE="$RAIZ/$MOD"
STEAM_DIR="${STEAM_DIR:-$HOME/.local/share/Steam}"
APPS="$STEAM_DIR/steamapps"
SDK="$APPS/common/XCOM 2 War of the Chosen SDK"
JOGO="$APPS/common/XCOM 2"
MODS_WOTC="$JOGO/XCom2-WarOfTheChosen/XComGame/Mods"
MODS_RAIZ="$JOGO/XComGame/Mods"   # o launcher da Firaxis só lista mods locais desta pasta
STAGING="$SDK/XComGame/Mods/$MOD"
LOG="$SDK/XComGame/Logs/Launch.log"
INSTALAR=1
[[ ${1:-} == --sem-instalar ]] && INSTALAR=0

falha() { echo "erro: $*" >&2; exit 1; }

[[ -d $SDK/Binaries/Win64 ]] || falha "SDK não encontrado em $SDK"
[[ -d $FONTE/Src/$MOD ]] || falha "fontes do mod não encontrados em $FONTE"
if [[ -z ${PROTON:-} ]]; then
	PROTON=$(ls -d "$APPS"/common/Proton\ [0-9]*/proton 2>/dev/null | sort -V | tail -1 || true)
fi
[[ -x ${PROTON:-} ]] || falha "Proton não encontrado (instale um Proton pela Steam ou defina PROTON=...)"
# no Proton o nome do processo é o caminho do Windows, então procura pela linha de comando
if pgrep -f 'XComGame\.(exe|com) make' >/dev/null; then
	falha "já há uma compilação do SDK rodando"
fi

# 1. base do SDK: Development/Src precisa ter os fontes do jogo (cópia única de SrcOrig)
if [[ ! -d $SDK/Development/Src/XComGame ]]; then
	echo "preparando Development/Src a partir de SrcOrig..."
	cp -a "$SDK/Development/SrcOrig/." "$SDK/Development/Src/"
fi

# 2. fontes do mod no SDK e pasta de staging (o compilador lê de lá)
rm -rf "$SDK/Development/Src/$MOD" "$STAGING"
cp -a "$FONTE/Src/$MOD" "$SDK/Development/Src/$MOD"
mkdir -p "$STAGING"
cp -a "$FONTE/." "$STAGING/"

# 3. compila
echo "compilando $MOD com $(basename "$(dirname "$PROTON")")..."
rm -f "$LOG"
# sem o .u anterior o compilador sempre recompila (o cp -a mantém as datas antigas dos fontes)
rm -f "$SDK/XComGame/Script/$MOD.u"
WIN_STAGING="Z:${STAGING//\//\\}"
(
	cd "$SDK/Binaries/Win64"
	STEAM_COMPAT_DATA_PATH="$APPS/compatdata/602410" \
	STEAM_COMPAT_CLIENT_INSTALL_PATH="$STEAM_DIR" \
	WINEDEBUG=-all \
	"$PROTON" run ./XComGame.com make -nopause -unattended -mods "$MOD" "$WIN_STAGING" >/dev/null 2>&1
)
# "proton run" volta antes do compilador terminar; o fim é a última linha do log
for _ in $(seq 1 600); do
	[[ -f $LOG ]] && tr -d '\r' <"$LOG" | grep -q "Log file closed" && break
	sleep 1
done
tr -d '\r' <"$LOG" 2>/dev/null | grep -q "Log file closed" || falha "o compilador não terminou em 10 min (veja $LOG)"

RESUMO=$(tr -d '\r' <"$LOG" | grep -E "(Success|Failure) - [0-9]+ error" | tail -1 || true)
tr -d '\r' <"$LOG" | grep -E "$MOD.*: (Error|Warning)," || true
[[ -n $RESUMO ]] || falha "resultado da compilação não encontrado no log ($LOG)"
echo "$RESUMO"
[[ $RESUMO == *"Success - 0 error"* ]] || falha "a compilação falhou"

[[ -f $SDK/XComGame/Script/$MOD.u ]] || falha "o compilador não gerou $MOD.u"
mkdir -p "$STAGING/Script"
cp -f "$SDK/XComGame/Script/$MOD.u" "$STAGING/Script/$MOD.u"
echo "gerado: $STAGING/Script/$MOD.u ($(stat -c %s "$STAGING/Script/$MOD.u") bytes)"

# 4. instala no jogo (nunca o Script/XComGame.u: ele substituiria o código do jogo)
if (( INSTALAR )); then
	pgrep -fi 'xcom2\.exe' >/dev/null && echo "aviso: o XCOM 2 está aberto; o mod novo só vale depois de reiniciar o jogo"
	mkdir -p "$MODS_WOTC/$MOD" "$MODS_RAIZ"
	rsync -a --delete --exclude 'Script/XComGame.u' "$STAGING/" "$MODS_WOTC/$MOD/"
	[[ -e $MODS_RAIZ/$MOD ]] || ln -sfn "$MODS_WOTC/$MOD" "$MODS_RAIZ/$MOD"
	echo "instalado em $MODS_WOTC/$MOD"
fi
