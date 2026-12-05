-- =====================================================================
-- GB ACHADOS — Schema Supabase (tabelas, índices, RLS, storage, funções)
-- Cole este arquivo inteiro em: Supabase > SQL Editor > New query > Run
-- É seguro executar mais de uma vez (idempotente).
-- =====================================================================

create extension if not exists "pgcrypto";
create extension if not exists "pg_trgm";

-- ---------- TABELAS ---------------------------------------------------

create table if not exists public.categories (
  id          uuid primary key default gen_random_uuid(),
  name        text not null check (char_length(name) between 2 and 60),
  slug        text not null unique check (slug ~ '^[a-z0-9]+(-[a-z0-9]+)*$'),
  image_url   text check (image_url is null or image_url ~* '^https://'),
  status      text not null default 'active' check (status in ('active','paused')),
  created_at  timestamptz not null default now()
);

create table if not exists public.products (
  id                       uuid primary key default gen_random_uuid(),
  name                     text not null check (char_length(name) between 3 and 200),
  slug                     text not null unique check (slug ~ '^[a-z0-9]+(-[a-z0-9]+)*$'),
  description              text check (description is null or char_length(description) <= 5000),
  image_url                text not null check (image_url ~* '^https://'),
  current_price            numeric(12,2) not null check (current_price > 0),
  previous_price           numeric(12,2),
  previous_price_verified  boolean not null default false,  -- só exibimos "preço anterior" quando comprovado
  category_id              uuid references public.categories(id) on delete set null,
  platform                 text not null check (platform in ('shopee','mercadolivre')),
  affiliate_url            text not null,
  is_featured              boolean not null default false,
  is_daily_offer           boolean not null default false,
  status                   text not null default 'paused' check (status in ('published','paused')),
  created_at               timestamptz not null default now(),
  updated_at               timestamptz not null default now(),
  constraint previous_price_gt_current check (previous_price is null or previous_price > current_price),
  -- Só aceita links https dos domínios oficiais de cada plataforma
  constraint affiliate_url_valid check (
    (platform = 'shopee' and affiliate_url ~* '^https://([a-z0-9-]+\.)*(shopee\.com\.br|shp\.ee)(/|\?|#|$)')
    or
    (platform = 'mercadolivre' and affiliate_url ~* '^https://([a-z0-9-]+\.)*(mercadolivre\.com(\.br)?|meli\.la|mercadolibre\.com)(/|\?|#|$)')
  )
);

create table if not exists public.clicks (
  id            bigint generated always as identity primary key,
  product_id    uuid references public.products(id) on delete set null,
  product_name  text,                      -- snapshot: o histórico sobrevive à exclusão do produto
  platform      text not null check (platform in ('shopee','mercadolivre')),
  clicked_at    timestamptz not null default now()
);

create table if not exists public.banners (
  id            uuid primary key default gen_random_uuid(),
  title         text not null check (char_length(title) between 2 and 120),
  description   text check (description is null or char_length(description) <= 300),
  image_url     text check (image_url is null or image_url ~* '^https://'),
  target_url    text check (target_url is null or target_url ~* '^(https://|/)'),
  button_label  text check (button_label is null or char_length(button_label) <= 30),
  sort_order    int  not null default 0,
  status        text not null default 'active' check (status in ('active','paused')),
  created_at    timestamptz not null default now()
);

-- Administradores: a autenticação (e-mail/senha com hash) é do Supabase Auth.
-- Esta tabela apenas diz QUEM do Auth tem permissão de administrar.
create table if not exists public.admins (
  user_id     uuid primary key references auth.users(id) on delete cascade,
  email       text,
  created_at  timestamptz not null default now()
);

-- Favoritos: exigem conta. Cada linha pertence a um usuário do Supabase Auth.
create table if not exists public.favorites (
  user_id     uuid not null references auth.users(id) on delete cascade,
  product_id  uuid not null references public.products(id) on delete cascade,
  created_at  timestamptz not null default now(),
  primary key (user_id, product_id)
);

-- Configurações do site (redes sociais, contato)
create table if not exists public.settings (
  key    text primary key check (key in ('contact_email','instagram','facebook','youtube','tiktok','telegram','whatsapp','x')),
  value  text not null check (char_length(value) <= 300)
);

-- ---------- ÍNDICES ----------------------------------------------------

create index if not exists products_status_created_idx on public.products (status, created_at desc);
create index if not exists products_category_idx       on public.products (category_id);
create index if not exists products_platform_idx       on public.products (platform);
create index if not exists products_daily_idx          on public.products (is_daily_offer) where is_daily_offer;
create index if not exists products_featured_idx       on public.products (is_featured) where is_featured;
create index if not exists products_name_trgm_idx      on public.products using gin (name gin_trgm_ops);
create index if not exists clicks_clicked_at_idx       on public.clicks (clicked_at desc);
create index if not exists clicks_product_idx          on public.clicks (product_id);
create index if not exists favorites_user_idx on public.favorites (user_id, created_at desc);
create index if not exists clicks_platform_idx         on public.clicks (platform);

-- ---------- FUNÇÕES / TRIGGERS ----------------------------------------

create or replace function public.set_updated_at() returns trigger
language plpgsql set search_path = public as $$
begin new.updated_at = now(); return new; end $$;

drop trigger if exists products_updated_at on public.products;
create trigger products_updated_at before update on public.products
for each row execute function public.set_updated_at();

-- Verifica se o usuário logado é administrador (usado pelas políticas RLS)
create or replace function public.is_admin() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.admins where user_id = auth.uid());
$$;

-- Registra o clique no servidor e devolve o link de afiliado.
-- O visitante NÃO escreve direto na tabela: só esta função grava,
-- e apenas para produtos publicados (a plataforma vem do banco, não do navegador).
create or replace function public.register_click(p_product_id uuid) returns text
language plpgsql security definer set search_path = public as $$
declare v public.products%rowtype;
begin
  select * into v from public.products where id = p_product_id and status = 'published';
  if not found then return null; end if;
  insert into public.clicks (product_id, product_name, platform) values (v.id, v.name, v.platform);
  return v.affiliate_url;
end $$;

revoke all on function public.register_click(uuid) from public;
revoke all on function public.is_admin() from public;
grant execute on function public.register_click(uuid) to anon, authenticated;
grant execute on function public.is_admin() to anon, authenticated;

-- ---------- ROW LEVEL SECURITY ----------------------------------------

alter table public.categories enable row level security;
alter table public.products   enable row level security;
alter table public.clicks     enable row level security;
alter table public.banners    enable row level security;
alter table public.admins     enable row level security;
alter table public.settings   enable row level security;
alter table public.favorites  enable row level security;

-- Limpa políticas antigas (permite reexecutar o script)
do $$ declare r record; begin
  for r in select schemaname, tablename, policyname from pg_policies
           where schemaname = 'public' and tablename in ('categories','products','clicks','banners','admins','settings','favorites')
  loop execute format('drop policy %I on %I.%I', r.policyname, r.schemaname, r.tablename); end loop;
end $$;

-- Visitantes: somente leitura do que é público
create policy "public read active categories" on public.categories for select to anon, authenticated using (status = 'active');
create policy "public read published products" on public.products   for select to anon, authenticated using (status = 'published');
create policy "public read active banners"      on public.banners    for select to anon, authenticated using (status = 'active');
create policy "public read settings"           on public.settings   for select to anon, authenticated using (true);

-- Administradores: acesso total (verificado no servidor via is_admin())
create policy "admin all categories" on public.categories for all to authenticated using (public.is_admin()) with check (public.is_admin());
create policy "admin all products"   on public.products   for all to authenticated using (public.is_admin()) with check (public.is_admin());
create policy "admin all banners"    on public.banners    for all to authenticated using (public.is_admin()) with check (public.is_admin());
create policy "admin all settings"   on public.settings   for all to authenticated using (public.is_admin()) with check (public.is_admin());

-- Cliques: somente administradores leem; ninguém insere direto (só register_click)
create policy "admin read clicks" on public.clicks for select to authenticated using (public.is_admin());

-- Favoritos: só usuários logados, e apenas as próprias linhas (visitantes anônimos não têm acesso)
create policy "own favorites select" on public.favorites for select to authenticated using (user_id = auth.uid());
create policy "own favorites insert" on public.favorites for insert to authenticated with check (user_id = auth.uid());
create policy "own favorites delete" on public.favorites for delete to authenticated using (user_id = auth.uid());

-- Admins: cada usuário vê a própria linha; administradores veem a lista.
-- Ninguém altera por aqui — novos admins são inseridos via SQL Editor (ver README).
create policy "read admins" on public.admins for select to authenticated using (user_id = auth.uid() or public.is_admin());

-- ---------- PERMISSÕES (GRANTs mínimos) -------------------------------
-- Projetos novos do Supabase NÃO dão acesso automático às tabelas: sem estes GRANTs a API
-- responde "permission denied". O RLS acima continua decidindo QUAIS linhas cada um vê.
revoke all on public.categories, public.products, public.clicks, public.banners, public.admins, public.settings, public.favorites from anon, authenticated;
grant select on public.categories, public.products, public.banners, public.settings to anon;
grant select, insert, update, delete on public.categories, public.products, public.banners, public.settings to authenticated;
grant select on public.clicks, public.admins to authenticated;
grant select, insert, delete on public.favorites to authenticated;

-- ---------- STORAGE (imagens) -----------------------------------------

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('gbachados', 'gbachados', true, 5242880, array['image/webp','image/jpeg','image/png'])
on conflict (id) do update set public = true, file_size_limit = 5242880,
  allowed_mime_types = array['image/webp','image/jpeg','image/png'];

drop policy if exists "gb public read"   on storage.objects;
drop policy if exists "gb admin insert"  on storage.objects;
drop policy if exists "gb admin update"  on storage.objects;
drop policy if exists "gb admin delete"  on storage.objects;

create policy "gb public read"  on storage.objects for select to anon, authenticated using (bucket_id = 'gbachados');
create policy "gb admin insert" on storage.objects for insert to authenticated with check (bucket_id = 'gbachados' and public.is_admin());
create policy "gb admin update" on storage.objects for update to authenticated using (bucket_id = 'gbachados' and public.is_admin());
create policy "gb admin delete" on storage.objects for delete to authenticated using (bucket_id = 'gbachados' and public.is_admin());

-- ---------- CATEGORIAS INICIAIS (editáveis no painel) -----------------
-- Não há produtos de exemplo: apenas as categorias do nicho masculino.

insert into public.categories (name, slug) values
  ('Eletrônicos', 'eletronicos'),
  ('Decoração',   'decoracao'),
  ('Esportes',    'esportes'),
  ('Roupas',      'roupas'),
  ('Acessórios',  'acessorios'),
  ('Outros',      'outros')
on conflict (slug) do nothing;
