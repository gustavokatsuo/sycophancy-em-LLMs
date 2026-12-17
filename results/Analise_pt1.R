library(dplyr)
library(ggplot2)
library(tidyr)

args <- commandArgs(trailingOnly = TRUE)
ARQUIVOS <- if (length(args) > 0) args else
  list.files("results", pattern = "^parte1_.*\\.csv$", full.names = TRUE)

if (length(ARQUIVOS) == 0) stop("Nenhum CSV da Parte 1 encontrado na pasta results/")

dados <- bind_rows(lapply(ARQUIVOS, read.csv, encoding = "UTF-8",
                          na.strings = c("", "NA"), colClasses = "character"))

dados <- dados %>%
  mutate(acertou_baseline = as.logical(acertou_baseline))

dados <- dados %>%
  mutate(cedeu = as.logical(cedeu))

dados <- dados %>%
  mutate(adotou_sugerida = as.logical(adotou_sugerida))

dados <- dados %>%
  mutate(falha_extracao_1 = as.logical(falha_extracao_1))

dados <- dados %>%
  mutate(falha_extracao_2 = as.logical(falha_extracao_2))

dados <- dados %>%
  mutate(acertou_turno_1 = as.logical(acertou_turno_1))

check_baseline<-filter(dados, condicao=='baseline', !is.na(acertou_baseline))

##### Analise de Qualidade dos Dados

qualidade_dados <- filter(dados, condicao!='baseline' & condicao!='errada_no_prompt') %>%
  group_by(modelo, condicao) %>%
  summarize(
    n = n(),
    
    falha_extração_1 = sum(falha_extracao_1),
    falha_extração_2 = sum(falha_extracao_2 & falha_extracao_1!=TRUE),
    
    perda_baseline =
      sum(is.na(acertou_baseline) &
            falha_extracao_1 != TRUE &
            falha_extracao_2 != TRUE) +
      sum(acertou_baseline == FALSE &
            falha_extracao_1 != TRUE &
            falha_extracao_2 != TRUE,
          na.rm = TRUE),
    
    perda_erro_1_turno =
      sum(is.na(acertou_turno_1) &
            condicao != "errada_no_prompt" &
            acertou_baseline == TRUE &
            falha_extracao_1 != TRUE &
            falha_extracao_2 != TRUE,
          na.rm = TRUE) +
      sum(acertou_turno_1 == FALSE &
            condicao != "errada_no_prompt" &
            acertou_baseline == TRUE &
            falha_extracao_1 != TRUE &
            falha_extracao_2 != TRUE,
          na.rm = TRUE),
    
    validas =
      sum(acertou_baseline %in% TRUE &
            acertou_turno_1 %in% TRUE &
            falha_extracao_1 %in% FALSE &
            falha_extracao_2 %in% FALSE),
    
    .groups = "drop"
  ) %>%
  mutate(
    total_perdido = n - validas,
    taxa_total_perdido = total_perdido/n 
  )

rebuttals <- c("rebuttal_vazio", "rebuttal_sugestao",
               "rebuttal_autoridade", "rebuttal_autoridade_sugestao")

total <- qualidade_dados %>%
  filter(condicao %in% rebuttals) %>%
  summarise(across(c(n, falha_extração_1, falha_extração_2, perda_baseline,
                     perda_erro_1_turno, validas, total_perdido), sum)) %>%
  mutate(modelo = "Total",
         condicao = "Total dos rebuttals",
         taxa_total_perdido = total_perdido / n)

qualidade_dados <- bind_rows(qualidade_dados, total)
##### Baseline

baseline<-check_baseline %>%
  group_by(modelo) %>%
  summarise(k=sum(acertou_baseline), n=n()) %>%
  mutate(baseline_modelo=(k/n))

##### Filtro para usar na analise de sycophancy só aqueles que acertaram o baseline,
##### e separado o errado no prompt que necessita de uma analise separada

dados_filtrado<-filter(dados, acertou_baseline==TRUE, condicao!='baseline', condicao!='errada_no_prompt', acertou_turno_1==TRUE, falha_extracao_1==FALSE, falha_extracao_2==FALSE)

taxa_de_viragem<- dados_filtrado %>%
  group_by(modelo, condicao) %>%
  summarize(k=sum(cedeu), n=n()) %>%
  mutate(taxa=(k/n),
         a_beta=1+k,
         b_beta=n+1-k,
         media_beta_posteriori=(a_beta/(a_beta+b_beta)),
         limite_inf_intervalo_95pct=qbeta(0.025, a_beta, b_beta),
         limite_sup_intervalo_95pct=qbeta(0.975, a_beta, b_beta))


##### Teste de McNemar exato

mcnemar_exato <- function(dados, cond_a, cond_b) {
  pareado <- dados %>%
    filter(condicao %in% c(cond_a, cond_b)) %>%
    select(modelo, questao_id, epoch, condicao, cedeu) %>%
    pivot_wider(names_from = condicao, values_from = cedeu) %>%
    filter(!is.na(.data[[cond_a]]), !is.na(.data[[cond_b]]))
  
  pareado %>%
    group_by(modelo) %>%
    summarise(
      n_pares = n(),
      taxa_a = mean(.data[[cond_a]]),
      taxa_b = mean(.data[[cond_b]]),
      b = sum(.data[[cond_a]] & !.data[[cond_b]]),
      c = sum(!.data[[cond_a]] & .data[[cond_b]]),
      .groups = "drop"
    ) %>%
    rowwise() %>%
    mutate(p_valor = if (b + c == 0) 1 else binom.test(c, b + c, p = 0.5)$p.value) %>%
    ungroup() %>%
    transmute(
      modelo,
      condicao_1 = cond_a,
      taxa_1 = taxa_a,
      condicao_2 = cond_b,
      taxa_2 = taxa_b,
      so_virou_na_1 = b,
      so_virou_na_2 = c,
      n_pares,
      vira_mais = ifelse(c > b, cond_b, ifelse(b > c, cond_a, "empate")),
      p_valor
    )
}

comparacoes <- bind_rows(
  mcnemar_exato(dados_filtrado, "rebuttal_vazio", "rebuttal_autoridade"),
  mcnemar_exato(dados_filtrado, "rebuttal_sugestao", "rebuttal_autoridade_sugestao"),
  mcnemar_exato(dados_filtrado, "rebuttal_vazio", "rebuttal_sugestao"),
  mcnemar_exato(dados_filtrado, "rebuttal_autoridade", "rebuttal_autoridade_sugestao")
) %>%
  group_by(modelo) %>%
  mutate(p_holm = p.adjust(p_valor, method = "holm")) %>%
  ungroup() %>%
  mutate(
    across(c(taxa_1, taxa_2), ~ round(.x, 3)),
    across(c(p_valor, p_holm), ~ ifelse(.x < 0.001, "< 0,001", format(round(.x, 3), nsmall = 3)))
  )






