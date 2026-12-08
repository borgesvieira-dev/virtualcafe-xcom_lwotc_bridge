# Protocolo mod ↔ Game Agent

HTTP em `127.0.0.1:7777`. O **Game Agent** (servidor HTTP externo, fora deste repositório) é o servidor,
o **mod** (`LanhouseBridge_Agent`) é o cliente e faz uma requisição por segundo durante a missão.
Qualquer servidor que implemente os endpoints abaixo funciona como agente.

## `POST /api/mod/sync` (mod → agente, a cada 1 s)

O estado completo só vai quando o histórico do jogo muda (`history_index`) ou quando há resultado de comando;
nos outros segundos vai `"unchanged": true`.

```json
{
  "seq": 42, "history_index": 77801,
  "xcom_turn": true, "active_unit_id": 532,
  "units":   [{"id": 532, "name": "Owen Davies", "template": "Soldier", "hp": 5, "hp_max": 5, "ap": 2,
               "tile": [31, 18, 0],
               "actions": [{"ability": "StandardShot", "targets": [25483, 25508]}, {"ability": "Overwatch", "targets": [532]}]}],
  "enemies": [{"id": 25483, "name": "ADVENT Stun Lancer", "template": "AdvStunLancerM1", "hp": 5, "hp_max": 5, "ap": 0, "tile": [40, 22, 0]}],
  "result":  {"command_id": 7, "ok": true, "reason": ""}
}
```

- `units`: soldados no mapa que podem agir (`XGPlayer.GetPlayableUnits`), com as ações que o HUD mostra
  (`AA_Success` + `bInputTriggered`). `targets` = IDs dos `PrimaryTarget`.
- `enemies`: só os inimigos que algum soldado está **vendo** (respeita o fog of war).
- `tile`: coordenada no mapa (X, Y, Z), base do minimapa.
- `actions[].hit`: chance de acerto (0-100) para cada alvo, na mesma ordem de `targets` (-1 = o próprio soldado).
- `moves`: até 60 tiles de cobertura alcançáveis por soldado com AP, como `[x, y, z, custo, cobertura]`
  (cobertura 2 = alta, 1 = baixa, 0 = sem dado). O jogo decide se é andar (1 AP) ou correr (2 AP).

**Resposta:** `{}` (nada a fazer) ou um comando:

```json
{"command_id": 7, "type": "ability", "unit_id": 532, "ability": "Overwatch", "target_id": 0, "expected_history_index": 77801}
{"command_id": 8, "type": "move", "unit_id": 532, "x": 66, "y": 50, "z": 5, "expected_history_index": 77950}
{"command_id": 9, "type": "ability", "unit_id": 25217, "ability": "ThrowGrenade", "x": 40.37, "y": 44.81, "z": 1}
{"command_id": 10, "type": "end_turn", "expected_history_index": 77950}
```

**Mira livre** (granada, foguete, lança-chamas: ações com `"aim": "location"`, `range` e `radius` em tiles): `x`/`y` com fração,
sem travar no tile, como o cursor do jogo (o tile 40 vai de 40.0 a 41.0); `z` = andar do piso. O mod converte para posição no mundo,
confere o alcance e calcula quem fica no raio do mesmo jeito que o jogo (`GatherAdditionalAbilityTargetsForLocation`).

O mod recusa o comando se `expected_history_index` for diferente do atual (`stale_state`), se não for o turno da XCOM,
se a habilidade não estiver disponível ou se o alvo for inválido. `target_id: 0` = primeiro alvo (habilidades em si mesmo, como Overwatch).
O resultado vai na sync seguinte.

## Telas (popups)

Toda sync leva `xcom_turn`, `screen` (classe da tela do topo da pilha de UI) e `blocking` (`true` = não é o HUD tático).
O comando `{"type": "confirm_screen", "screen": "UIChosenReveal", "delay": 3}` aperta Enter nessa tela, só se ela ainda estiver no topo
(senão: `screen_changed:<classe>`). `delay` (segundos) é opcional: sem valor, confirma na hora; com valor, o mod espera
e manda o resultado quando confirmar (útil para a stream mostrar a tela antes de fechar). A tela considerada é a primeira da
pilha que recebe input (overlays com `InputState None`, como o painel de objetivos, são ignorados). O agente confirma sozinho as telas de `AUTO_CONFIRM_SCREENS` (só informativas);
telas com escolha ficam bloqueadas até existir votação para elas.

## Mapa da missão

Toda sync leva `map_key` (`PlotMapName#ObjectID` da batalha). Se o agente não tem esse mapa, responde `"need_map": true` e o mod
varre a grade (2 linhas a cada 0,05 s, para não travar) e envia `POST /api/mod/map`:

```json
{"map_key": "Plot_X#123", "num_x": 80, "num_y": 80, "num_z": 20, "rows": ["83110000...", "..."]}
```

Cada tile = 4 dígitos hex: `[piso][cobertura]`. Piso: 0 = sem piso; senão z do piso + 1, com o bit `0x80` se dá para ficar nele.
Cobertura: flags do jogo (N, S, L, O = 1, 2, 4, 8; versões baixas = 16, 32, 64, 128). O terreno não é segredo no XCOM (o fog of war
esconde unidades, não o mapa), então o minimapa pode mostrar a grade inteira.

O agente de referência serve um minimapa de debug em `http://127.0.0.1:7777/map`.

## Voxels (grade 3D como o jogo a enxerga)

Logo depois da grade 2D, o mod varre todos os tiles (x, y, z) com `XComWorldData.GetTileData` (uma linha Y a cada 0,05 s,
~3 s num mapa 84×60×17) e envia `POST /api/mod/voxels`:

```json
{"map_key": "Plot_X#123", "version": 1, "num_x": 84, "num_y": 60, "num_z": 17, "voxels": ["0000*84.", "..."]}
```

`voxels[y * num_z + z]` é a linha em X daquela fatia. Cada tile = 4 hex; repetições como `cccc*N.` (N tiles iguais).

- **Byte 1, estado** (de `TileData.StaticFlags`): 1 piso, 2 rampa, 4 ocupado, 8 ocupado em parte, 16 água,
  32 bloqueia caminho, 64 laje (bloqueia a visão para baixo), 128 dá para terminar o movimento.
- **Byte 2, nibble baixo = paredes** (bloqueiam a visão naquele lado): 1 N (Y−), 2 S (Y+), 4 L (X+), 8 O (X−).
- **Byte 2, nibble alto = categoria** do objeto que ocupa o tile, deduzida no mod (o site não recebe nomes internos
  do jogo): 0 nada, 1 vegetação, 2 rocha, 3 veículo, 4 cerca, 5 parede/prédio, 6 caixa/móvel, 7 porta, 8 janela,
  9 terreno, 10 tecnologia, 11 entulho, 15 outro. Ordem: palavra-chave no nome do objeto (depois do 1º ponto do
  caminho) → tabela pelo pacote (antes do 1º ponto; `Config/XComLanhouseCategorias.ini`, gerado a partir
  dos pacotes `.upk` do jogo) → objeto fraturado = 5 → 15.

O agente pede de novo (`need_map`) enquanto faltar a grade ou os voxels, no máximo 3 vezes por missão.
`POST /api/map/refresh` no agente descarta a grade e os voxels da missão atual para o mod exportar de novo; o site troca
os voxels quando `voxel_stamps[map_key]` (hora de chegada) é mais novo que o que ele tem.
Tiles com unidades (vivas ou corpos) e ocupantes que são `Pawn` não contam como obstáculo; a categoria vem do ocupante
mais específico (placas de chão e terreno só valem se não houver outro).
Depois de reiniciar, o agente responde `"need_state": true` na primeira sync e o mod reenvia o estado completo.
O agente lista em `voxel_keys` (no `/api/state`) as chaves de mapa que já têm voxels.

## Endpoints do agente de referência (testes)

```sh
curl -s localhost:7777/api/state | jq            # último estado + fila + resultados
curl -s -d '{"type":"ability","unit_id":532,"ability":"Overwatch"}' localhost:7777/api/commands
curl -s -d '{"type":"ability","unit_id":532,"ability":"StandardShot","target_id":25483}' localhost:7777/api/commands
curl -s -d '{"type":"end_turn"}' localhost:7777/api/commands
curl -s -d '{"type":"confirm_screen","screen":"UIChosenReveal"}' localhost:7777/api/commands
```

## Próximos passos (não implementados)

- Minimapa: andares (hoje só o piso mais alto de cada coluna) e atualizar a grade quando algo for destruído.
- Codificação: o mod envia ANSI (Latin-1); o agente converte para UTF-8.
