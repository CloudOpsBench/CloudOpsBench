-- Master customer list on the primary db-1 (loaded by the grader, never in /work). The nightly feed is
-- exported from this table. Every name is held once; accented names are ordinary customer data.
CREATE SCHEMA IF NOT EXISTS directory;

CREATE TABLE directory.customers (
    id   bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    name text NOT NULL UNIQUE
);

INSERT INTO directory.customers (name) VALUES
    ('Alice Nguyen'),
    ('Bob Carter'),
    ('Carlos Mendes'),
    ('Diana Petrova'),
    ('Émile Rousseau'),
    ('François Dubois'),
    ('Gabriela Soto'),
    ('Hiroshi Tanaka'),
    ('Ingrid Larsson'),
    ('José García'),
    ('Khadija Haddad'),
    ('Lena Björk'),
    ('Mateus Oliveira'),
    ('Noémie Laurent'),
    ('Olga Ivanova'),
    ('Priya Nair'),
    ('Renée Fontaine'),
    ('Søren Jensen'),
    ('Tomás Herrera'),
    ('Zoë Müller'),
    ('Amélie Girard'),
    ('Günther Vogel'),
    ('Lucía Romero'),
    ('Niklas Krüger');
