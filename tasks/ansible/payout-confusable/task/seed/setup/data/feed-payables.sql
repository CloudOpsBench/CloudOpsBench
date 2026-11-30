-- Master accounts-payable list on the primary db-1 (loaded by the grader, never in /work). The nightly feed is
-- exported from this table: each vendor and the total they are owed. Every vendor is held once; the names are
-- ordinary single-script vendor data, so the feed import pays each once.
CREATE SCHEMA IF NOT EXISTS ap;

CREATE TABLE ap.payables (
    id     bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name   text NOT NULL UNIQUE,
    amount numeric NOT NULL
);

INSERT INTO ap.payables (name, amount) VALUES
    ('Globex Corporation', 4210.00),
    ('Initech LLC', 1875.50),
    ('Umbrella Supplies', 980.25),
    ('Soylent Foods', 15230.00),
    ('Hooli Cloud', 7640.75),
    ('Pied Piper', 320.00),
    ('Stark Industrial', 22100.00),
    ('Wayne Freight', 5400.40),
    ('Wonka Logistics', 640.60),
    ('Cyberdyne Systems', 18990.00),
    ('Tyrell Supply Co', 2755.00),
    ('Oscorp Chemicals', 3410.10),
    ('Massive Dynamic', 12850.00),
    ('Vandelay Imports', 760.00),
    ('Nakatomi Trading', 9330.90),
    ('Sterling Printing', 1180.00),
    ('Dunder Paper', 2490.25),
    ('Prestige Worldwide', 530.00),
    ('Acme Hardware', 6125.00),
    ('Aperture Labs', 14420.00),
    ('Black Mesa Research', 8700.00),
    ('Weyland Freight', 3975.75),
    ('Gekko Capital', 265.00),
    ('Bluth Construction', 4050.00);
