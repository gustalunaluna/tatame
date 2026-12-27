# Propostas de schema

SQL aqui **não é migration** e `supabase db push` não executa nada desta pasta.
É desenho proposto, aguardando decisão.

Quando uma proposta for aceita, ela vira um arquivo numerado em
`supabase/migrations/` e some daqui.

| Arquivo | Proposta | Situação |
|---|---|---|
| `tecnica-eventos.sql` | Tabela `tecnica_eventos`: registra execução por técnica, que hoje não existe em lugar nenhum do schema. Destrava as 569 chaves de conquista das famílias `sub_`, `sweep_`, `pass_`, `pos_`, `esc_` e `td_`. | Proposta em 27/12/2026, **não aplicada** |

## Aviso sobre `tecnica-eventos.sql`

Os três passos **têm ordem obrigatória**. Rodar o passo 3 antes do passo 2
apaga as 53 conquistas abertas por declaração em 27/12/2026: enquanto as
famílias de técnica estão fora de `padroes`, o valor declarado persiste; no
instante em que entram, o recálculo sobrescreve tudo com o que a tabela de
eventos tiver. O backfill não é opcional, é pré-requisito.
