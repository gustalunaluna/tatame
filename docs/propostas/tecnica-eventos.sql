-- ============================================================================
-- PROPOSTA (NAO APLICADA) - campo de execucao por tecnica
-- Projeto: jqcuysthbcdbohkavfeb (Tatame) | Escrita em 27/12/2026
-- ============================================================================
-- PROBLEMA
--   719 das 1006 conquistas (71% do catalogo) nao tem fonte de dado. As
--   familias sub_, sweep_, pass_, pos_, esc_ e td_ somam 569 chaves e 113
--   slugs distintos, e nao existe em lugar nenhum do schema a contagem de
--   quantas vezes uma tecnica especifica funcionou:
--     - training_partners.subs_for e AGREGADO e nao diz QUAL finalizacao
--     - trainings.techniques e texto livre
--   Por isso o degrau x1 abre por outro caminho do app e x10, x25, x50, x100
--   e x250 ficam parados em zero para sempre.
--
-- ACHADO QUE DEFINE O DESENHO
--   A taxonomia JA EXISTE no catalogo. Todas as 569 chaves obedecem
--   ^[a-z]+_[a-z0-9]+_[0-9]+$, zero mal-formadas. Entao familia e slug saem
--   de split_part(key,'_',1) e split_part(key,'_',2) sem tabela de-para.
--   A tabela nova so precisa referenciar esse par.
--
-- *** AVISO QUE IMPORTA MAIS QUE O RESTO ***
--   Em 27/12/2026 foram abertas 53 conquistas POR DECLARACAO DELE, incluindo
--   progresso 10 em nove familias de finalizacao. Enquanto essas familias NAO
--   estao em padroes, esse valor persiste. No instante em que o PASSO 3 abaixo
--   as registrar em padroes, o proximo recalculo SOBRESCREVE tudo com o que a
--   tabela de eventos tiver. Por isso o PASSO 2 (backfill das declaracoes) nao
--   e opcional: sem ele, aplicar o PASSO 3 APAGA o que foi gravado hoje.
--   Ordem obrigatoria: 1, depois 2, depois 3. Nunca 3 antes de 2.
-- ============================================================================


-- ----------------------------------------------------------------------------
-- PASSO 1 - a tabela
-- ----------------------------------------------------------------------------
create table if not exists public.tecnica_eventos (
  id           uuid primary key default gen_random_uuid(),
  user_id      uuid not null references auth.users(id) on delete cascade,

  -- de onde veio. Os dois sao opcionais: uma declaracao em lote nao tem nem
  -- treino nem luta associada, e e exatamente isso que declarado=true marca.
  training_id  uuid references public.trainings(id) on delete set null,
  luta_id      uuid references public.lutas(id)     on delete set null,

  data         date not null,

  -- par que casa com o catalogo. 'sub' + 'kimura' -> sub_kimura_*
  familia      text not null check (familia in ('sub','sweep','pass','pos','esc','td')),
  slug         text not null check (slug ~ '^[a-z0-9]+$'),

  -- UMA linha pode valer N execucoes. E o que permite gravar "mais de 10
  -- kimuras" sem inventar 10 eventos com 10 datas falsas.
  quantidade   integer not null default 1 check (quantidade > 0),

  -- contra quem, para as familias subblack_*, winsub_* e beat_*
  oponente_faixa text check (oponente_faixa is null or oponente_faixa in
                   ('Branca','Azul','Roxa','Marrom','Preta','Coral','Vermelha')),

  contexto     text not null default 'treino'
                 check (contexto in ('treino','competicao','open_mat','seminario')),

  -- A COLUNA MAIS IMPORTANTE DA TABELA.
  -- false = evento observado, com data real, de uma sessao especifica.
  -- true  = ele contou depois, em lote, sem data. Conta para conquista, MAS
  --         fica separavel para sempre. E a diferenca entre registro e relato,
  --         que ate hoje so existia escrita dentro de notes.
  declarado    boolean not null default false,

  notas        text,
  created_at   timestamptz not null default now()
);

-- Integridade real: so aceita par (familia, slug) que exista no catalogo.
-- Mata erro de digitacao, que num schema de 113 slugs e questao de tempo.
create or replace function public.tecnica_evento_valida()
returns trigger language plpgsql stable as $$
begin
  if not exists (
    select 1 from public.achievement_catalog c
    where split_part(c.key,'_',1) = new.familia
      and split_part(c.key,'_',2) = new.slug
  ) then
    raise exception 'Par (%, %) nao existe no achievement_catalog', new.familia, new.slug;
  end if;
  return new;
end $$;

drop trigger if exists trg_tecnica_evento_valida on public.tecnica_eventos;
create trigger trg_tecnica_evento_valida
  before insert or update of familia, slug on public.tecnica_eventos
  for each row execute function public.tecnica_evento_valida();

create index if not exists idx_tecnica_eventos_user_fam_slug
  on public.tecnica_eventos (user_id, familia, slug);
create index if not exists idx_tecnica_eventos_user_data
  on public.tecnica_eventos (user_id, data desc);

alter table public.tecnica_eventos enable row level security;

create policy tecnica_eventos_dono on public.tecnica_eventos
  for all to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());


-- ----------------------------------------------------------------------------
-- PASSO 2 - backfill das declaracoes de 27/12 (OBRIGATORIO ANTES DO PASSO 3)
-- ----------------------------------------------------------------------------
-- Nove familias com "mais de 10" declarado. quantidade=10 porque 10 e o PISO
-- que ele afirmou, nao a contagem. Mesma regra do lote de treino.
insert into public.tecnica_eventos
  (user_id, data, familia, slug, quantidade, declarado, notas)
select 'ea610c02-ebd1-4b7c-93ef-57bffdba8793'::uuid, '2026-12-27', 'sub', s, 10, true,
  'Declarado por ele em 27/12/2026, mais de 10 execucoes, sem data informada. 10 e o piso declarado e nao a contagem. REVISAR contra dado real se um dia houver registro por rola, substituindo e nao somando.'
from unnest(array['armlockb','omoplatab','triangulob','mataleaob','kimura',
                  'americana','katagatame','bowarrow','botinha']) s;

-- Primeiras vezes declaradas no mesmo dia, quantidade 1.
insert into public.tecnica_eventos
  (user_id, data, familia, slug, quantidade, declarado, notas)
select 'ea610c02-ebd1-4b7c-93ef-57bffdba8793'::uuid, '2026-12-27', f, s, 1, true,
  'Primeira vez declarada por ele em 27/12/2026, sem data informada.'
from (values
  ('sub','toehold'),('sub','heelhook'),('sub','wristlock'),('sub','gogoplata'),
  ('sub','armtriangle'),('sub','estrangcostas'),
  ('sweep','tesoura'),('sweep','balao'),('sweep','dlr'),('sweep','slx'),
  ('sweep','aranha'),('sweep','lasso'),('sweep','borboleta'),('sweep','meia'),
  ('sweep','joelhosh'),('sweep','overhook'),('sweep','berimbolosw'),
  ('pass','stack'),('pass','legdrag'),('pass','longstep'),('pass','bodylock'),
  ('pass','smash'),('pass','saltando'),
  ('esc','tridef'),('esc','matadef'),('esc','kimdef'),('esc','legdef'),
  ('pos','kob'),('pos','northsouth')
) v(f,s)
where not exists (
  select 1 from public.tecnica_eventos e
  where e.user_id='ea610c02-ebd1-4b7c-93ef-57bffdba8793'::uuid
    and e.familia=v.f and e.slug=v.s
);


-- ----------------------------------------------------------------------------
-- PASSO 3 - religar as familias em recalcular_conquistas
-- ----------------------------------------------------------------------------
-- NAO rode isto antes do PASSO 2. Ver o aviso no topo.
--
-- Nao da para listar 113 slugs como literal em padroes. O bloco abaixo gera as
-- metricas dinamicamente, com nome tec_<familia>_<slug>, e o join vira por
-- stem da chave em vez de regex literal.
--
-- (a) dentro da funcao, depois do insert de pretas_no_dia:
--
--   insert into _metricas (familia, valor)
--   select 'tec_' || e.familia || '_' || e.slug, sum(e.quantidade)
--   from public.tecnica_eventos e
--   where e.user_id = eu
--   group by 1;
--
-- (b) e o CTE alvo ganha um segundo braco, por UNION ALL, casando pelo stem:
--
--   alvo as (
--     select a.id, a.target, m.valor, a.unlocked as estava,
--            least(m.valor, a.target)::int as novo_progresso
--     from public.achievements a
--     join padroes p on a.key ~ p.padrao
--     join _metricas m on m.familia = p.familia
--     where a.user_id = eu and a.target is not null
--     union all
--     select a.id, a.target, m.valor, a.unlocked,
--            least(m.valor, a.target)::int
--     from public.achievements a
--     join _metricas m
--       on m.familia = 'tec_' || split_part(a.key,'_',1)
--                            || '_' || split_part(a.key,'_',2)
--     where a.user_id = eu and a.target is not null
--       and a.key ~ '^(sub|sweep|pass|pos|esc|td)_[a-z0-9]+_[0-9]+$'
--   ),
--
-- Isso cobre as 569 chaves de uma vez, sem enumerar slug nenhum.


-- ----------------------------------------------------------------------------
-- VERIFICACAO depois de aplicar os tres passos
-- ----------------------------------------------------------------------------
-- Tem que devolver progresso 10 nas nove familias e NAO pode devolver zero.
--   select key, title, progress, target, unlocked
--   from public.achievements
--   where user_id = 'ea610c02-ebd1-4b7c-93ef-57bffdba8793'
--     and key like 'sub_kimura_%' order by target;
--
-- E o que e declarado contra observado, que e a conta que importa no futuro:
--   select declarado, count(*) linhas, sum(quantidade) execucoes
--   from public.tecnica_eventos
--   where user_id = 'ea610c02-ebd1-4b7c-93ef-57bffdba8793' group by 1;
