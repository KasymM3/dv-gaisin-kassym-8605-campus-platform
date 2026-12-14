-- Run as root after ops/mysql-accounts.py has created the accounts and schema.
GRANT SELECT, INSERT, UPDATE, DELETE ON campus.items TO 'app_rw'@'%';
GRANT SELECT ON campus.* TO 'app_ro'@'%';
