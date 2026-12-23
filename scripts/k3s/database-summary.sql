SELECT 'server_version=' || current_setting('server_version_num')::int / 10000;
SELECT 'collation=' || datcollate FROM pg_database WHERE datname = current_database();
SELECT 'extension ' || extname || '=' || extversion FROM pg_extension ORDER BY extname;
SELECT 'rows ' || table_name || '=' || (xpath('/row/c/text()', query_to_xml(format('SELECT count(*) AS c FROM public.%I', table_name), false, true, '')))[1]
FROM information_schema.tables
WHERE table_schema = 'public' AND table_type = 'BASE TABLE'
ORDER BY table_name COLLATE "C";
