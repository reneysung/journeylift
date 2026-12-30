-- 漫途資安修補：公開金鑰只剩讀取（2026-12-30）
-- 在 Supabase 後台 SQL Editor 執行（專案 zsebcpfblecwumbaxeaz）。
-- ⚠️ 一定要等 worker 新版（後台走 secret key 代理）上線、發文腳本改好之後才跑，
--    否則後台與發文會全部被擋。
-- 只動漫途的 articles / categories / regions / keywords 與 storage 的 article-images；
-- ivylife 的 ivy_* 表與 ivy-images 桶不動。

-- ── 0) 先看現況（結果留紀錄）────────────────────────────────────────────
select schemaname, tablename, policyname, cmd, roles, qual, with_check
from pg_policies
where (schemaname = 'public' and tablename in ('articles', 'categories', 'regions', 'keywords'))
   or (schemaname = 'storage' and tablename = 'objects')
order by schemaname, tablename, policyname;

-- ── 1) 收緊 ─────────────────────────────────────────────────────────────
begin;

do $$
declare r record;
begin
  -- 漫途四張表：舊規則全部拿掉，下面重建只讀規則
  for r in
    select policyname, tablename from pg_policies
    where schemaname = 'public' and tablename in ('articles', 'categories', 'regions', 'keywords')
  loop
    execute format('drop policy %I on public.%I', r.policyname, r.tablename);
  end loop;

  -- 圖床：只拿掉 article-images 的新增／修改／刪除規則（讀取規則保留）
  for r in
    select policyname from pg_policies
    where schemaname = 'storage' and tablename = 'objects' and cmd <> 'SELECT'
      and (coalesce(qual, '') || coalesce(with_check, '')) like '%article-images%'
  loop
    execute format('drop policy %I on storage.objects', r.policyname);
  end loop;
end $$;

alter table public.articles   enable row level security;
alter table public.categories enable row level security;
alter table public.regions    enable row level security;
alter table public.keywords   enable row level security;

create policy public_read_published on public.articles
  for select to anon, authenticated using (status = 'published');
create policy public_read on public.categories for select to anon, authenticated using (true);
create policy public_read on public.regions    for select to anon, authenticated using (true);
create policy public_read on public.keywords   for select to anon, authenticated using (true);

-- 權限層也收掉（雙保險）；secret key 走 service_role，不受影響
revoke insert, update, delete, truncate
  on public.articles, public.categories, public.regions, public.keywords
  from anon, authenticated;

commit;

-- ── 2) 收緊後再看一次 ───────────────────────────────────────────────────
select schemaname, tablename, policyname, cmd, roles, qual, with_check
from pg_policies
where (schemaname = 'public' and tablename in ('articles', 'categories', 'regions', 'keywords'))
   or (schemaname = 'storage' and tablename = 'objects')
order by schemaname, tablename, policyname;

-- ── 還原（萬一要退回原狀才用）────────────────────────────────────────────
-- 2026-12-30 收緊前實查的原規則（第 0 步結果）：
--   articles   "Anyone can read published"  SELECT to public using (true)   ← 名稱寫 published，實際全部可讀
--   articles   "Anyone can write"           ALL    to public using (true) with check (true)
--   categories "Anyone can read categories" SELECT to public using (true)
--   categories "Anyone can write categories" ALL   to public using (true)
--   keywords   read_keywords  SELECT to public using (true)
--   keywords   write_keywords ALL    to public using (true)
--   regions    read_regions   SELECT to public using (true)
--   regions    write_regions  ALL    to public using (true)
--   storage.objects "Admin delete images" DELETE to public using (bucket_id = 'article-images')
--   storage.objects "Admin upload images" INSERT to public with check (bucket_id = 'article-images')
--   storage.objects "Public read images"  SELECT to public using (bucket_id = 'article-images')   ← 保留不動
--   storage.objects allow_anon_insert_ivy / allow_ivy_insert  INSERT to anon (ivy-images)      ← ivylife 的，不動
-- 還原指令：
-- begin;
-- drop policy public_read_published on public.articles;
-- drop policy public_read on public.categories; drop policy public_read on public.regions; drop policy public_read on public.keywords;
-- create policy "Anyone can read published" on public.articles for select to public using (true);
-- create policy "Anyone can write" on public.articles for all to public using (true) with check (true);
-- create policy "Anyone can read categories" on public.categories for select to public using (true);
-- create policy "Anyone can write categories" on public.categories for all to public using (true);
-- create policy read_keywords on public.keywords for select to public using (true);
-- create policy write_keywords on public.keywords for all to public using (true);
-- create policy read_regions on public.regions for select to public using (true);
-- create policy write_regions on public.regions for all to public using (true);
-- create policy "Admin delete images" on storage.objects for delete to public using (bucket_id = 'article-images');
-- create policy "Admin upload images" on storage.objects for insert to public with check (bucket_id = 'article-images');
-- grant insert, update, delete, truncate on public.articles, public.categories, public.regions, public.keywords to anon, authenticated;
-- commit;
