-- ============================================================================
-- 046 — Conquista sem padrão não conta
-- ============================================================================
-- `recalcular_conquistas` decide o que recalcular por uma lista interna
-- chamada `padroes`, que liga uma família de métrica a um padrão de chave.
-- A lista cobria volume, horas, rolas, Gi, No-Gi, meses, sequências,
-- parceiros e pretas no mesmo dia — e nada mais.
--
-- Toda chave fora dessa lista nunca era tocada. O degrau x1 abria por outro
-- caminho do app, e x10, x25, x50, x100 e x250 ficavam parados em zero para
-- sempre. Medindo o maior `progress` por categoria:
--
--   Frequência  765   ← na lista
--   Social       44   ← na lista
--   Estudo       27   ← na lista
--   Parceiro     16   ← na lista
--   Finalização   1   ← fora, 245 conquistas
--   Raspagem      1   ← fora, 100 conquistas
--   Passagem      1   ← fora,  80 conquistas
--   Queda         1   ← fora,  80 conquistas
--   Lendária      0   ← fora,  59 conquistas
--   Competição    1   ← fora,  47 conquistas
--   Vitória       1   ← fora,  39 conquistas
--   Escape        1   ← fora,  37 conquistas
--   Controle      1   ← fora,  32 conquistas
--
-- São 719 das 1006 conquistas, 71% do catálogo, num sistema que nunca rodou.
-- O sintoma vinha sendo anotado desde julho/2026 como "bug do triângulo",
-- como se fosse específico de técnica. Não era.
--
-- Esta migração religa apenas Vitória e Competição, porque são as únicas
-- famílias com dado real no banco hoje. Define:
--
--   vitória sobre uma faixa = finalizações a favor em rola registrada contra
--   parceiro daquela faixa (training_partners.subs_for) + vitórias em
--   competição oficial contra aquela faixa (lutas).
--
-- As famílias por técnica (sub_, sweep_, pass_, pos_, esc_, td_ — 569 chaves,
-- 113 slugs) continuam FORA de propósito: não existe no schema contagem de
-- execução por técnica, e registrá-las sem fonte só colocaria número falso.
-- A proposta de schema que resolve isso está em docs/propostas/, junto com o
-- aviso de ordem de aplicação, que não é opcional.
--
-- Resto da função mantido idêntico.
-- ============================================================================

create or replace function public.recalcular_conquistas()
 returns integer
 language plpgsql
 security definer
 set search_path to 'public'
as $fn$
declare
  eu uuid := auth.uid();
  novas integer := 0;
  parciais integer := 0;
begin
  if eu is null then
    raise exception 'Sem sessao';
  end if;

  drop table if exists _metricas;
  create temp table _metricas (familia text primary key, valor numeric);

  with t as (
    select * from public.trainings where user_id = eu and duration_min > 0
  ),
  dias_todos as (
    select date,
           count(*) filter (where duration_min > 0) as sessoes,
           coalesce(sum(rolls), 0) as rolls,
           least(count(*) filter (where duration_min > 0), 1)::int as treinou
    from public.trainings where user_id = eu group by date
  ),
  dias as (select date, sessoes, rolls from dias_todos where sessoes > 0),
  ilhas as (
    select treinou,
           date - (row_number() over (order by date))::int as grupo
    from dias_todos
  ),
  semanas as (
    select date_trunc('week', date)::date as semana, max(treinou) as treinou
    from dias_todos group by 1
  ),
  ilhas_semana as (
    select treinou,
           semana - ((row_number() over (order by semana)) * 7)::int as grupo
    from semanas
  )
  insert into _metricas (familia, valor)
            select 'treinos',      (select count(*) from t)
  union all select 'horas',        (select coalesce(sum(duration_min), 0) / 60.0 from t)
  union all select 'rolas',        (select coalesce(sum(rolls), 0) from t)
  union all select 'gi',           (select count(*) from t where type = 'Gi')
  union all select 'nogi',         (select count(*) from t where type = 'No-Gi')
  union all select 'meses',        (select count(distinct date_trunc('month', date)) from t)
  union all select 'duplos',       (select count(*) from dias where sessoes >= 2)
  union all select 'rolas_no_dia', (select coalesce(max(rolls), 0) from dias)
  union all select 'seq_dias',
    (select coalesce(max(c), 0) from (select sum(treinou) c from ilhas group by grupo) x)
  union all select 'seq_semanas',
    (select coalesce(max(c), 0) from (select sum(treinou) c from ilhas_semana group by grupo) x)
  union all select 'tecnicas_dominadas',
    (select count(*) from public.techniques where user_id = eu and mastery >= 4)
  union all select 'videos',
    (select count(*) from public.techniques
     where user_id = eu and coalesce(btrim(video_url), '') <> '')
  union all select 'analises',
    (select count(*) from public.analyses where user_id = eu)
  union all select 'parceiros_distintos',
    (select count(distinct coalesce(tp.partner_id::text, lower(btrim(tp.partner_name))))
     from public.training_partners tp
     where tp.owner_id = eu and public.tp_vale(tp.confirmacao, tp.created_at));

  insert into _metricas (familia, valor)
  select 'parceiro_' || lower(f.cor),
         (select count(distinct coalesce(tp.partner_id::text, lower(btrim(tp.partner_name))))
          from public.training_partners tp
          where tp.owner_id = eu
            and tp.partner_belt = f.cor
            and public.tp_vale(tp.confirmacao, tp.created_at))
  from (values ('Branca'), ('Azul'), ('Roxa'), ('Marrom'), ('Preta'), ('Coral')) f(cor);

  insert into _metricas (familia, valor)
  select 'pretas_no_dia', coalesce(max(q), 0) from (
    select count(distinct coalesce(tp.partner_id::text, lower(btrim(tp.partner_name)))) as q
    from public.training_partners tp
    join public.trainings t on t.id = tp.training_id
    where tp.owner_id = eu and tp.partner_belt = 'Preta'
      and public.tp_vale(tp.confirmacao, tp.created_at)
    group by t.date
  ) x;

  -- ADICIONADO NA 046: as famílias Vitória e Competição nunca estiveram em
  -- `padroes`, por isso beat_*_1 abria por outro caminho do app e todo degrau
  -- acima ficava parado em zero para sempre.
  -- Vitória sobre uma faixa = finalizações a favor em rola registrada contra
  -- parceiro daquela faixa + vitórias em competição oficial contra aquela faixa.
  insert into _metricas (familia, valor)
  select 'vitoria_' || lower(f.cor),
         (select coalesce(sum(greatest(tp.subs_for, 0)), 0)
          from public.training_partners tp
          where tp.owner_id = eu
            and tp.partner_belt = f.cor
            and public.tp_vale(tp.confirmacao, tp.created_at))
         +
         (select count(*)
          from public.lutas l
          where l.user_id = eu
            and l.resultado = 'vitoria'
            and l.oponente_faixa = f.cor)
  from (values ('Branca'), ('Azul'), ('Roxa'), ('Marrom'), ('Preta'), ('Coral')) f(cor);

  insert into _metricas (familia, valor)
            select 'comp_vitorias',
    (select count(*) from public.lutas where user_id = eu and resultado = 'vitoria')
  union all select 'comp_vit_pontos',
    (select count(*) from public.lutas
     where user_id = eu and resultado = 'vitoria' and metodo = 'pontos')
  union all select 'comp_vit_finalizacao',
    (select count(*) from public.lutas
     where user_id = eu and resultado = 'vitoria' and metodo = 'finalizacao');

  with padroes(familia, padrao) as (values
    ('treinos',             '^(vol_train|logs)_[0-9]+$'),
    ('horas',               '^hours_[0-9]+$'),
    ('rolas',               '^(rolls_total|spar)_[0-9]+$'),
    ('gi',                  '^vol_gi_[0-9]+$'),
    ('nogi',                '^vol_nogi_[0-9]+$'),
    ('meses',               '^months_active_[0-9]+$'),
    ('duplos',              '^twoaday_[0-9]+$'),
    ('rolas_no_dia',        '^rollsday_[0-9]+$'),
    ('seq_dias',            '^(streak_days_|streak_)[0-9]+$'),
    ('seq_semanas',         '^streak_weeks_[0-9]+$'),
    ('tecnicas_dominadas',  '^study_mastery_[0-9]+$'),
    ('videos',              '^videos_[0-9]+$'),
    ('analises',            '^analyses_[0-9]+$'),
    ('parceiros_distintos', '^partners_div_[0-9]+$'),
    ('parceiro_branca',     '^partner_white_[0-9]+$'),
    ('parceiro_azul',       '^partner_blue_[0-9]+$'),
    ('parceiro_roxa',       '^partner_purple_[0-9]+$'),
    ('parceiro_marrom',     '^partner_brown_[0-9]+$'),
    ('parceiro_preta',      '^partner_black_[0-9]+$'),
    ('parceiro_coral',      '^partner_coral_[0-9]+$'),
    ('pretas_no_dia',       '^blacks_sameday_[0-9]+$'),
    -- ADICIONADOS NA 046
    ('vitoria_branca',      '^beat_white_[0-9]+$'),
    ('vitoria_azul',        '^beat_blue_[0-9]+$'),
    ('vitoria_roxa',        '^beat_purple_[0-9]+$'),
    ('vitoria_marrom',      '^beat_brown_[0-9]+$'),
    ('vitoria_preta',       '^beat_black_[0-9]+$'),
    ('vitoria_coral',       '^beat_coral_[0-9]+$'),
    ('comp_vitorias',       '^comp_wins_[0-9]+$'),
    ('comp_vit_pontos',     '^winpts_count_[0-9]+$'),
    ('comp_vit_finalizacao','^winsub_count_[0-9]+$')
  ),
  alvo as (
    select a.id, a.target, m.valor, a.unlocked as estava,
           least(m.valor, a.target)::int as novo_progresso
    from public.achievements a
    join padroes p on a.key ~ p.padrao
    join _metricas m on m.familia = p.familia
    where a.user_id = eu and a.target is not null
  ),
  mexidas as (
    update public.achievements a
    set progress = alvo.novo_progresso,
        unlocked = a.unlocked or alvo.valor >= alvo.target,
        unlocked_date = case
          when a.unlocked then a.unlocked_date
          when alvo.valor >= alvo.target then current_date
          else a.unlocked_date
        end
    from alvo
    where a.id = alvo.id
      and (a.progress is distinct from alvo.novo_progresso
           or (not a.unlocked and alvo.valor >= alvo.target))
    returning (not alvo.estava and alvo.valor >= alvo.target) as abriu
  )
  select count(*) filter (where abriu) into novas from mexidas;

  with m as (select familia, valor from _metricas),
  marcos(chave, atingido) as (
             select 'first_log',     (select valor from m where familia='treinos') >= 1
    union all select 'first_roll',    (select valor from m where familia='rolas') >= 1
    union all select 'first_week',    (select valor from m where familia='seq_dias') >= 7
    union all select 'month_streak',  (select valor from m where familia='seq_dias') >= 30
    union all select 'two_a_day',     (select valor from m where familia='duplos') >= 1
    union all select 'two_blacks',    (select valor from m where familia='pretas_no_dia') >= 2
    union all select 'train_white',   (select valor from m where familia='parceiro_branca') >= 1
    union all select 'train_blue',    (select valor from m where familia='parceiro_azul') >= 1
    union all select 'train_purple',  (select valor from m where familia='parceiro_roxa') >= 1
    union all select 'train_brown',   (select valor from m where familia='parceiro_marrom') >= 1
    union all select 'train_black',   (select valor from m where familia='parceiro_preta') >= 1
    union all select 'partner_coral', (select valor from m where familia='parceiro_coral') >= 1
  ),
  mexidas as (
    update public.achievements a
    set unlocked = true, unlocked_date = coalesce(a.unlocked_date, current_date)
    from marcos k
    where a.user_id = eu and a.key = k.chave and k.atingido and not a.unlocked
    returning 1
  )
  select count(*) into parciais from mexidas;
  novas := novas + parciais;

  with escada(chave, pos, grau) as (values
    ('grad_branca_1', 1, 1), ('grad_branca_2', 1, 2), ('grad_branca_3', 1, 3),
    ('grad_branca4',  1, 4),
    ('grad_azul',     2, 0), ('grad_azul_1',   2, 1), ('grad_azul_2',   2, 2),
    ('grad_azul_3',   2, 3), ('grad_azul_4',   2, 4),
    ('grad_roxa',     3, 0), ('grad_roxa_1',   3, 1), ('grad_roxa_2',   3, 2),
    ('grad_roxa_3',   3, 3), ('grad_roxa_4',   3, 4),
    ('grad_marrom',   4, 0), ('grad_marrom_1', 4, 1), ('grad_marrom_2', 4, 2),
    ('grad_marrom_3', 4, 3), ('grad_marrom_4', 4, 4),
    ('grad_preta',    5, 0), ('grad_preta_1',  5, 1), ('grad_preta_2',  5, 2),
    ('grad_preta_3',  5, 3), ('grad_preta_4',  5, 4), ('grad_preta_5',  5, 5),
    ('grad_preta_6',  5, 6),
    ('grad_coral_7',  6, 7), ('grad_coral_8',  6, 8),
    ('grad_vermelha_9', 7, 9), ('grad_vermelha_10', 7, 10)
  ),
  atual as (
    select coalesce(o.pos, 0) as pos, coalesce(p.degrees, 0) as graus
    from public.profiles p
    left join (values ('Branca',1),('Azul',2),('Roxa',3),('Marrom',4),
                      ('Preta',5),('Coral',6),('Vermelha',7)) o(cor, pos)
      on o.cor = p.belt
    where p.user_id = eu
  ),
  abrir as (
    select e.chave from escada e, atual a
    where e.pos < a.pos or (e.pos = a.pos and e.grau <= a.graus)
  ),
  mexidas as (
    update public.achievements a
    set unlocked = true, unlocked_date = coalesce(a.unlocked_date, current_date)
    from abrir b
    where a.user_id = eu and a.key = b.chave and not a.unlocked
    returning 1
  )
  select count(*) into parciais from mexidas;
  novas := novas + parciais;

  drop table if exists _metricas;
  return novas;
end $fn$;
