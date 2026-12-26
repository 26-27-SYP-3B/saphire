use serde::{Deserialize, Serialize};
use tokio_rusqlite::rusqlite;

use crate::{db, respond::Failure};

pub const ROLE_USER: &str = "user";
pub const ROLE_ADMIN: &str = "admin";

/// A row of the "user" table. Only username and password are credentials; the password is kept
/// as a bcrypt hash and never serialized, so an answer cannot hand it out. The role is account
/// metadata used by the administration endpoints, not another login field.
#[derive(Debug, PartialEq, Serialize, Deserialize)]
pub struct User  {
    pub id: i64,
    pub username: String,
    #[serde(skip)]
    pub password_hash: String,
    pub role: String,
}

pub fn ensure_table(conn: &rusqlite::Connection) -> rusqlite::Result<()> {
    conn.execute(
        "CREATE TABLE IF NOT EXISTS user  (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            username TEXT NOT NULL UNIQUE,
            password_hash TEXT NOT NULL,
            role TEXT NOT NULL DEFAULT 'user'
        )",
        (),
    )?;
    ensure_role_column(conn)?;

    // An existing database has no administrator yet. Make its oldest account the initial
    // administrator, but never take the role away from an account an admin already manages.
    conn.execute(
        "UPDATE user SET role = 'admin'
         WHERE id = (SELECT MIN(id) FROM user)
           AND NOT EXISTS (SELECT 1 FROM user WHERE role = 'admin')",
        (),
    )?;
    Ok(())
}

/// `CREATE TABLE IF NOT EXISTS` does not add a column to an existing user table. Add only the
/// role column when an older database needs it; all values are fixed literals.
fn ensure_role_column(conn: &rusqlite::Connection) -> rusqlite::Result<()> {
    let mut statement = conn.prepare("PRAGMA table_info(user)")?;
    let names = statement.query_map((), |row| row.get::<_, String>(1))?;
    let mut have = Vec::new();
    for name in names {
        have.push(name?);
    }
    if !have.iter().any(|column| column == "role") {
        conn.execute("ALTER TABLE user ADD COLUMN role TEXT NOT NULL DEFAULT 'user'", ())?;
    }
    Ok(())
}

/// Finds a user by its normalized username. Always parameterized.
pub fn get_by_username(conn: &rusqlite::Connection, username: &str) -> Result<User, Failure> {
    conn.query_row(
        "SELECT id, username, password_hash, role FROM user WHERE username = ?1",
        (username,),
        |row| {
            Ok(User {
                id: row.get(0)?,
                username: row.get(1)?,
                password_hash: row.get(2)?,
                role: row.get(3)?,
            })
        },
    )
    .map_err(db::failure)
}

pub fn get_by_id(conn: &rusqlite::Connection, id: i64) -> Result<User, Failure> {
    conn.query_row(
        "SELECT id, username, password_hash, role FROM user WHERE id = ?1",
        (id,),
        |row| {
            Ok(User {
                id: row.get(0)?,
                username: row.get(1)?,
                password_hash: row.get(2)?,
                role: row.get(3)?,
            })
        },
    )
    .map_err(db::failure)
}

pub fn list(conn: &rusqlite::Connection) -> Result<Vec<User>, Failure> {
    let mut statement = conn
        .prepare("SELECT id, username, password_hash, role FROM user ORDER BY id")
        .map_err(db::failure)?;
    let rows = statement
        .query_map((), |row| {
            Ok(User {
                id: row.get(0)?,
                username: row.get(1)?,
                password_hash: row.get(2)?,
                role: row.get(3)?,
            })
        })
        .map_err(db::failure)?;
    let mut users = Vec::new();
    for row in rows {
        users.push(row.map_err(db::failure)?);
    }
    Ok(users)
}

pub fn admin_count(conn: &rusqlite::Connection) -> Result<i64, Failure> {
    conn.query_row("SELECT COUNT(*) FROM user WHERE role = 'admin'", (), |row| row.get(0))
        .map_err(db::failure)
}

pub fn is_admin(user: &User) -> bool {
    user.role == ROLE_ADMIN
}

/// Saves the user and fills in its id. The first account is the initial administrator; later
/// registrations are ordinary users. Uniqueness is still enforced by the DB constraint.
pub fn insert(conn: &rusqlite::Connection, user: &mut User) -> Result<(), Failure> {
    // The role decision and the insert are one statement. A separate COUNT + INSERT could
    // let two processes sharing a database both decide that they are the first account.
    conn.execute(
        "INSERT INTO user(username, password_hash, role)
         VALUES (?1, ?2, CASE WHEN NOT EXISTS (SELECT 1 FROM user) THEN 'admin' ELSE 'user' END)",
        (&user.username, &user.password_hash),
    )
    .map_err(db::failure)?;

    user.id = conn.last_insert_rowid();
    user.role = conn
        .query_row("SELECT role FROM user WHERE id = ?1", (user.id,), |row| row.get(0))
        .map_err(db::failure)?;
    Ok(())
}

pub fn set_role(conn: &rusqlite::Connection, id: i64, role: &str) -> Result<User, Failure> {
    conn.execute("UPDATE user SET role = ?1 WHERE id = ?2", (role, id))
        .map_err(db::failure)?;
    get_by_id(conn, id)
}
