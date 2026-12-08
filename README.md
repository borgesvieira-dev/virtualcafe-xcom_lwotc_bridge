# virtualcafe-xcom_lwotc_bridge

**LanhouseBridge** is an XCOM 2: War of the Chosen mod (built for **Long War of the Chosen**) that connects a tactical
mission to an external program over local HTTP. Once per second it sends the tactical state to an agent and executes the
command the agent sends back. It is the game-side piece of Virtual Café, where an audience plays an XCOM campaign by voting.

*Português abaixo.*

## What it does
- Exports the tactical state: soldiers, visible enemies only (fog of war is respected), available abilities with hit chances,
  reachable cover tiles, turn and the top UI screen.
- Exports the mission map: a 2D floor/cover grid and the full 3D voxel grid the game uses, with a generic category per tile.
- Executes commands: abilities with a target, free-aim abilities (grenades, rockets, flamethrowers), moves, end turn,
  and confirming popups (optionally after a delay).
- Rejects stale commands through `expected_history_index`.

The protocol is documented (in Portuguese) in [`docs/protocolo-mod.md`](docs/protocolo-mod.md). The agent is a separate
program: anything that serves those endpoints on `127.0.0.1:7777` works.

## Requirements
- XCOM 2: War of the Chosen, [X2WOTCCommunityHighlander](https://github.com/X2CommunityCore/X2WOTCCommunityHighlander)
  and LWOTC.
- To build: the **XCOM 2 War of the Chosen SDK** (Steam, beta `full_content`).

## Build
- **Windows:** open `LanhouseBridge/` in ModBuddy and build as a regular mod.
- **Linux (Proton, no VM):** `tools/compilar-mod.sh` runs the SDK compiler through Proton and installs the mod
  (`--sem-instalar` only builds). Optional variables: `STEAM_DIR`, `PROTON`.

Never install the `Script/XComGame.u` that the build places in the mod folder: it would replace the game's code.
Prebuilt versions are published as GitHub Releases.

## Layout
```
LanhouseBridge/   mod source (Src, Config, Localization, .XComMod)
docs/             mod ↔ agent protocol
tools/            Linux build script
```

## License
[MIT](LICENSE). XCOM 2 is a trademark of Take-Two Interactive / 2K / Firaxis; this project is not affiliated with them.

---

## Português

**LanhouseBridge** é um mod do XCOM 2: War of the Chosen, feito para o **Long War of the Chosen**, que liga a missão tática a um
programa externo por HTTP local. A cada segundo ele envia o estado tático ao agente e executa o comando que vier na resposta.
É a parte do jogo do Virtual Café, onde o público joga uma campanha de XCOM votando.

- **Protocolo:** [`docs/protocolo-mod.md`](docs/protocolo-mod.md).
- **Compilar no Linux:** `tools/compilar-mod.sh` (Proton + SDK do WOTC, beta `full_content`). No Windows, pelo ModBuddy.
- **Requisitos:** WOTC, Community Highlander e LWOTC.
- **Licença:** MIT.
