# Sourced by the postgres image only on an empty volume.
psql -v ON_ERROR_STOP=1 --username "$POSTGRES_USER" --dbname "$POSTGRES_DB" <<'SQL'
\getenv password APP_PASSWORD
CREATE ROLE pixelforge LOGIN PASSWORD :'password';
ALTER DATABASE pixelforge OWNER TO pixelforge;
SQL
