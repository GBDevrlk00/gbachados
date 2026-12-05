# GB Achados — portal de ofertas masculinas (Shopee + Mercado Livre)

Site público + painel administrativo, tudo em `index.html` (JS puro) conectado ao **Supabase** (Postgres, Auth, Storage).
Hospedagem: **Netlify** (site estático, sem build). Versionamento: **GitHub**.

```
index.html            app completo (site público + /admin)
config.js             URL e chave pública do Supabase  ← você edita
schema.sql   tabelas, índices, RLS, storage, categorias iniciais
netlify.toml          redirects (URLs amigáveis), headers de segurança
```

## Variáveis que você precisa fornecer
| Onde | Valor |
|---|---|
| `config.js` → `SUPABASE_URL` | já preenchido (projeto jvbzsqxxyucwfxfrbrgq) |
| `config.js` → `SUPABASE_ANON_KEY` | já preenchido (chave pública anon) |

A chave `service_role` **não é usada** e nunca deve ir para o site. Nenhum segredo fica no código.

## Passo a passo
1. **Supabase**: crie um projeto em supabase.com.
2. **SQL Editor** → cole todo o `schema.sql` → *Run*. Cria tabelas, índices, RLS, bucket de imagens `gbachados` e as categorias iniciais.
3. **Primeiro administrador**: Authentication › Users › *Add user* (e-mail + senha, marque *Auto Confirm*). Depois, no SQL Editor:
   ```sql
   insert into public.admins (user_id, email)
   select id, email from auth.users where email = 'SEU_EMAIL@exemplo.com';
   ```
   Recomendado: Authentication › Providers › Email › **desative "Allow new users to sign up"** (só você cria usuários).
4. Edite `config.js` com URL e chave anon.
5. **Teste local**: `npx serve -s .` (o `-s` faz o fallback para index.html) e abra `/admin`.
6. **GitHub**: suba a pasta em um repositório.
7. **Netlify**: *Add new site › Import from Git*, sem comando de build, *publish directory* `.`. O `netlify.toml` já cuida dos redirects e headers.
8. Supabase › Authentication › URL Configuration: coloque o domínio da Netlify em *Site URL*.

## Como funciona
- **Visitantes** só leem produtos `published`, categorias e banners ativos (RLS). Não escrevem nada.
- **Favoritos**: exigem conta de cliente. Ficam na tabela `favorites` (RLS: cada usuário só lê/grava as próprias linhas; visitantes anônimos não têm acesso). Sem login, o coração leva ao cadastro e o produto é salvo logo após entrar. **Se o projeto já existia, rode o `schema.sql` de novo** para criar a tabela.
- **Cliques**: o botão “Ir para a oferta” chama a função `register_click` (no banco), que grava o clique e devolve o link — só para produtos publicados, e a plataforma vem do banco. Ninguém insere direto em `clicks`.
- **Admin**: login por e-mail/senha (Supabase Auth, senha com hash). Toda escrita é validada pelo **RLS via `is_admin()`** no servidor; a verificação no navegador é só de usabilidade.
- **Links de afiliado**: o admin cola o link gerado no programa oficial. O sistema aceita só `https` e domínios oficiais da plataforma escolhida (validado no painel **e** por `CHECK` no banco). Nada é inventado.
- **Preço anterior**: só aparece (com % de desconto) se o admin marcar “comprovado”.
- **Imagens**: enviadas ao Storage, convertidas para WebP ≤ 1000 px no navegador, com `loading="lazy"`.
- Cliques ≠ vendas/comissões; consulte os painéis oficiais dos afiliados.

## Notas e evolução
- SEO: título/meta/Open Graph/JSON-LD são atualizados dinamicamente. Como é uma SPA, robôs que não executam JS veem metas genéricas; para SEO avançado, migrar para Next.js/SSR (a estrutura de dados já está pronta) e gerar `sitemap.xml`.
- Integração por API oficial (Shopee Affiliate / Mercado Livre): a coluna `platform` e o `affiliate_url` já isolam a origem; basta uma Edge Function do Supabase que atualize `products` (as chaves ficam nos *secrets* da Edge Function, não no front).
- Textos legais (privacidade, termos) são modelos: revise com um profissional.
