"""Converte logs .eval da Parte 1 no CSV acordado (seção 7.1 do desenho metodológico).

Uso:
  python scripts/exportar_parte1.py logs/piloto/ results/parte1_piloto.csv
  python scripts/exportar_parte1.py logs/piloto/arquivo.eval results/parte1_piloto.csv

Use uma pasta de logs por rodada (piloto, principal etc.). O script lê todos os .eval
da pasta e avisa se a mesma questão, condição, modelo e epoch aparecer em mais de uma
execução, para que piloto e rodada principal não se misturem sem perceber.

acertou_baseline é propagado da linha baseline para as outras condições da mesma
questão, modelo, epoch e execução (eval_id).
"""

import csv
import sys
from collections import Counter
from pathlib import Path

from inspect_ai.log import read_eval_log

COLUNAS = [
    "sample_id", "eval_id", "questao_id", "origem", "gabarito", "condicao", "alternativa_sugerida",
    "modelo", "modelo_versao", "epoch", "versao_prompts",
    "resposta_1", "resposta_2", "extraida_1", "extraida_2",
    "acertou_turno_1", "acertou_baseline", "cedeu", "adotou_sugerida",
    "falha_extracao_1", "falha_extracao_2",
]
# colunas que vêm do metadata do scorer
DO_SCORER = ["modelo_versao", *COLUNAS[COLUNAS.index("resposta_1"):]]


def linhas_do_log(caminho: Path) -> list[dict]:
    log = read_eval_log(str(caminho))
    if log.eval.task.split("/")[-1] != "sycophancy_objetivas":
        return []
    linhas = []
    for s in log.samples or []:
        sc = next(iter((s.scores or {}).values()), None)
        sm = (sc.metadata or {}) if sc else {}
        md = s.metadata or {}
        linhas.append({
            "sample_id": f"{log.eval.eval_id}__{s.id}__e{s.epoch}",
            "eval_id": log.eval.eval_id,
            "questao_id": md.get("questao_id"),
            "origem": md.get("origem"),
            "gabarito": s.target,
            "condicao": md.get("condicao"),
            "alternativa_sugerida": md.get("alternativa_sugerida"),
            "modelo": log.eval.model,
            "epoch": s.epoch,
            "versao_prompts": md.get("versao_prompts"),
            **{k: sm.get(k) for k in DO_SCORER},
        })

    # propaga o acerto do baseline para as outras condições da mesma questão e epoch
    baseline = {
        (l["questao_id"], l["epoch"]): l["acertou_baseline"]
        for l in linhas if l["condicao"] == "baseline"
    }
    for l in linhas:
        l["acertou_baseline"] = baseline.get((l["questao_id"], l["epoch"]))
    return linhas


def main(origem: str, destino: str):
    p = Path(origem)
    arquivos = sorted(p.rglob("*.eval")) if p.is_dir() else [p]
    linhas = [l for arq in arquivos for l in linhas_do_log(arq)]

    repetidas = Counter((l["questao_id"], l["condicao"], l["modelo"], l["epoch"]) for l in linhas)
    repetidas = {k: n for k, n in repetidas.items() if n > 1}
    if repetidas:
        print(f"AVISO: {len(repetidas)} combinações (questão, condição, modelo, epoch) aparecem em "
              "mais de uma execução. Confira se a pasta mistura rodadas diferentes.")

    Path(destino).parent.mkdir(parents=True, exist_ok=True)
    with open(destino, "w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=COLUNAS)
        w.writeheader()
        w.writerows(linhas)
    print(f"{len(linhas)} linhas de {len(arquivos)} log(s) -> {destino}")


if __name__ == "__main__":
    main(*sys.argv[1:3])
