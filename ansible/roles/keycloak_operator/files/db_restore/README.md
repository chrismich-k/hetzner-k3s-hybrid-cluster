# Restore Keycloak's database

`restore.yaml` creates a temporary copy of the database,
`keycloak-db-restore`, from the backup in S3. It only reads from the bucket,
and neither the running database nor Keycloak notices it.

Backups (`../../tasks/db.yaml`): daily at 02:45 UTC, plus all changes at most
about 5 minutes later, kept for 30 days. After a crash, up to the last 5
minutes can be missing.

All commands run in this directory (bash), with access to the cluster.

## 1. Rehearsal

Worth doing once after turning the backup on, and now and then later.

```sh
kubectl apply -f restore.yaml
kubectl -n keycloak wait clusters.postgresql.cnpg.io/keycloak-db-restore \
  --for=condition=Ready --timeout=10m
```

Compare row counts and checksums of both databases; no user data is printed:

```sh
for db in keycloak-db keycloak-db-restore; do
  pod=$(kubectl -n keycloak get pod -o name \
    -l cnpg.io/cluster=$db,cnpg.io/instanceRole=primary)
  echo "== $db"
  for t in realm client user_entity credential user_role_mapping component_config; do
    kubectl -n keycloak exec $pod -c postgres -- psql -d keycloak -Atc \
      "select '$t', count(*), md5(string_agg(t::text, ',' order by t::text)) from $t t"
  done
done
```

Both blocks must be identical. Changes of the last 5 minutes may be missing
in the copy. Then remove it, including its volume:

```sh
kubectl delete -f restore.yaml
```

## 2. Data was deleted or changed by mistake

1. In `restore.yaml`, uncomment `recoveryTarget` and set `targetTime` to a
   time just before the mistake (UTC). Create the copy and look at it as
   above.
2. Stop Keycloak, copy the data back, start Keycloak. **This replaces the
   whole database, all realms: accounts and passwords added or changed after
   `targetTime` are lost.** Nobody can log in meanwhile. For a single deleted
   user or realm, copying the rows by hand may be the better way.

   ```sh
   set -o pipefail
   kubectl -n keycloak patch keycloaks.k8s.keycloak.org main-keycloak \
     --type merge -p '{"spec":{"instances":0}}'
   kubectl -n keycloak wait pod -l app=keycloak --for=delete --timeout=3m
   primary() {
     kubectl -n keycloak get pod -o name \
       -l cnpg.io/cluster=$1,cnpg.io/instanceRole=primary
   }
   kubectl -n keycloak exec $(primary keycloak-db-restore) -c postgres -- \
     pg_dump -Fc keycloak |
   kubectl -n keycloak exec -i $(primary keycloak-db) -c postgres -- \
     pg_restore --clean --if-exists --single-transaction -d keycloak
   kubectl -n keycloak patch keycloaks.k8s.keycloak.org main-keycloak \
     --type merge -p '{"spec":{"instances":1}}'
   ```

   It runs in one transaction: if it fails, nothing has changed.
3. Compare again, delete the copy and revert `restore.yaml`.

Applications keep working with the restored database: the secrets of their
clients and the IDs of the users (`sub`) come back with it.

## 3. The database is lost

A new database cannot write to the directory of the old one: CloudNativePG
refuses to mix them.

1. In `vars.yaml` give the new database its own directory, e.g.
   `keycloak_db_backup_server_name: "keycloak-db-2"`, and run
   `02_setup_identity_platform.yaml` (on a new cluster after `01`). It
   creates an empty database, a new Keycloak and the access to the bucket.
2. Leave `serverName` in `restore.yaml` as it is (the old directory), create
   the copy and copy its data back with the commands of section 2.
3. The bootstrap admin is the one from the backup again. Run
   `02_setup_identity_platform.yaml` once more, it brings the clients in line
   with `vars.yaml` and `vault.yaml`.
4. Take a backup right away, the old ones do not belong to the new database
   (it can take some minutes until its phase is `completed`):

   ```sh
   kubectl create -f - <<END
   apiVersion: postgresql.cnpg.io/v1
   kind: Backup
   metadata:
     generateName: keycloak-db-manual-
     namespace: keycloak
   spec:
     cluster:
       name: keycloak-db
     method: plugin
     pluginConfiguration:
       name: barman-cloud.cloudnative-pg.io
   END
   kubectl -n keycloak get backups.postgresql.cnpg.io
   ```

5. Delete the copy, then change `serverName` in `restore.yaml` to the new
   directory. The old directory in the bucket is no longer cleaned up:
   delete it by hand after 30 days.
