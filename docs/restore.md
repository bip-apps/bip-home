# Restoring from a backup

There's no `bip restore` command yet. These steps put a backup back on the same or a new computer.
Lost the box and the backup disk? If you [back up at a friend's](buddy.md), `sudo bip buddy restore` (with your
recovery kit) first brings back your photos and a `bip-home-restored-<date>.tar.gz` file to use here.
Run them as root (`sudo -i`). Replace the file name with yours.

```bash
B=/mnt/backup-disk/bip/bip-home-20260101-033000.tar.gz
mkdir -p /root/restore && tar xzf "$B" -C /root/restore && cd /root/restore
ls    # settings/  bipplay-data.tar.gz  immich-db.sql.gz  bippic.db  bippic-files.tar.gz  pocket-id.tar.gz
```

## 1. Settings and secrets

On a new computer, install bip-home first with the **same answers** (same email, apps and access), then:

```bash
bip uninstall                      # stop the services, keep the folders
cp settings/bip.conf /opt/bip-home/bip.conf
cp -a settings/secrets settings/certs /opt/bip-home/
cp settings/immich.env /opt/bip-home/immich/.env 2>/dev/null || true
```

## 2. BipPlay

```bash
bip apply                          # starts BipPlay with the restored key
docker exec -i bip-bipplay tar xzf - -C /data < bipplay-data.tar.gz
docker restart bip-bipplay
```

## 3. BipPic: Immich database, BipPic, Pocket ID

Follow Immich's guide for the database (<https://immich.app/docs/administration/backup-and-restore>); with
bip-home's folders it is:

```bash
cd /opt/bip-home/immich
docker compose down -v                       # Immich stopped, database volume removed
rm -rf /opt/bip-home/data/immich-db          # empty database folder
docker compose pull && docker compose create && docker start immich_postgres && sleep 10
gunzip --stdout /root/restore/immich-db.sql.gz \
  | sed "s/SELECT pg_catalog.set_config('search_path', '', false);/SELECT pg_catalog.set_config('search_path', 'public, pg_catalog', true);/g" \
  | docker exec -i immich_postgres psql --dbname=postgres --username=postgres
docker compose up -d
```

Your photos must be back in the photos folder (`/opt/bip-home/data/photos`) from your own photo copy.

```bash
cd /root/restore
docker stop bip-bippic bip-pocket-id
cp bippic.db /opt/bip-home/data/bippic/bippic.db
tar xzf bippic-files.tar.gz -C /opt/bip-home/data/bippic
tar xzf pocket-id.tar.gz -C /opt/bip-home/data/pocket-id
chown -R 1000:1000 /opt/bip-home/data/bippic /opt/bip-home/data/pocket-id
bip apply && bip doctor
```
