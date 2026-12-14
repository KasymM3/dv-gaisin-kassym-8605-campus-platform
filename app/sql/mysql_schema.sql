-- Run as the database admin before deploying the DML-only application account.
CREATE TABLE IF NOT EXISTS campus.items (
    id INT NOT NULL AUTO_INCREMENT PRIMARY KEY,
    title VARCHAR(200) NOT NULL,
    description TEXT NOT NULL,
    created_at DATETIME NOT NULL,
    attachment_key VARCHAR(300),
    attachment_name VARCHAR(200),
    attachment_type VARCHAR(100)
);
