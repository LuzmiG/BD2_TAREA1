-- ============================================================
--  SCRIPT PRÁCTICO: Transacciones y Bloqueos en PostgreSQL
--  Autora: Luz Miriam Gil Aguilar
--  Tarea Week_1: Understanding Transactions and Locking
-- ============================================================
--
--  INSTRUCCIONES DE USO:
--  Para los ejemplos de concurrencia abrir DOS ventanas
--  de consulta simultáneas:
--    - Sesión A : DBeaver
--    - Sesión B : pgAdmin
--  Ejecutar cada bloque EN EL ORDEN indicado.
-- ============================================================


-- ============================================================
-- PREPARACIÓN: Crear y poblar la tabla de pruebas
-- ============================================================

DROP TABLE IF EXISTS productos;

CREATE TABLE productos (
    id     SERIAL PRIMARY KEY,
    nombre TEXT,
    stock  INTEGER,
    precio NUMERIC
);

INSERT INTO productos (nombre, stock, precio) VALUES
    ('Laptop', 10, 1200),
    ('Mouse',  50, 25);

-- Verificar datos iniciales:
--  id | nombre | stock | precio
-- ----+--------+-------+--------
--   1 | Laptop |    10 |   1200
--   2 | Mouse  |    50 |     25
SELECT * FROM productos;


-- ============================================================
-- SECCIÓN 1: LOCK TABLE en modo SHARE
-- (Sesión A bloquea — Sesión B queda en espera)
-- ============================================================
-- Objetivo: Demostrar cómo un bloqueo explícito en modo SHARE
-- permite que otros lean pero impide cualquier modificación
-- hasta que la Sesión A libere el candado.
-- ============================================================

-- ── SESIÓN A — DBeaver (ejecutar primero) ───────────────────
BEGIN;
LOCK TABLE productos IN SHARE MODE;
-- Este bloqueo permite que otros hagan SELECT,
-- pero nadie puede hacer UPDATE/INSERT mientras esté activo.
-- Mantener abierta y pasar a Sesión B.


-- ── SESIÓN B — pgAdmin (ejecutar mientras Sesión A sigue abierta) ──
BEGIN;
UPDATE productos SET stock = stock - 1 WHERE nombre = 'Laptop';
-- RESULTADO: La consola se queda en espera (bloqueada).
-- El UPDATE no puede proceder porque Sesión A tiene el candado.


-- ── SESIÓN A — DBeaver: Liberar el candado ──────────────────
COMMIT;
-- En cuanto Sesión A confirma, Sesión B se desbloquea
-- y su UPDATE se procesa automáticamente.

-- ── SESIÓN B — pgAdmin: Confirmar ───────────────────────────
COMMIT;

-- Estado esperado tras ambos COMMIT:
--  Laptop: stock = 9  (el UPDATE de Sesión B finalmente se ejecutó)
--  Mouse:  stock = 50 (sin cambios)
SELECT * FROM productos;


-- ============================================================
-- SECCIÓN 2: Bloqueos implícitos a nivel de fila
-- (Conflicto directo y acceso a fila diferente)
-- ============================================================
-- Objetivo: Mostrar que PostgreSQL bloquea SOLO la fila
-- que está siendo editada, permitiendo trabajar en otras
-- filas de la misma tabla sin espera.
-- ============================================================

-- ── SESIÓN A — DBeaver: Bloqueo de fila ─────────────────────
BEGIN;
UPDATE productos SET precio = 1300 WHERE nombre = 'Laptop';
-- Sesión A posee el bloqueo implícito sobre la fila 'Laptop'.
-- No hacer COMMIT todavía.


-- ── SESIÓN B — pgAdmin: Conflicto directo ───────────────────
BEGIN;
UPDATE productos SET precio = 1400 WHERE nombre = 'Laptop';
-- RESULTADO: Espera forzada.
-- Dos sesiones no pueden editar la misma fila a la vez.


-- ── SESIÓN B — pgAdmin: Acceso a fila diferente ─────────────
UPDATE productos SET stock = 45 WHERE nombre = 'Mouse';
-- RESULTADO: UPDATE 1 — Éxito inmediato.
-- PostgreSQL permite trabajar en 'Mouse' porque el bloqueo
-- de Sesión A solo afecta a la fila de 'Laptop'.


-- ── SESIÓN A — DBeaver: Liberar el candado ──────────────────
COMMIT;
-- Al liberar, el UPDATE de Sesión B sobre 'Laptop' se procesa.


-- ── SESIÓN B — pgAdmin: Confirmar ───────────────────────────
COMMIT;

-- Estado esperado:
--  Laptop: precio = 1400  (Sesión B ganó, su UPDATE se aplicó último)
--  Mouse:  stock  = 45    (Sesión B lo modificó sin espera)
SELECT * FROM productos;


-- ============================================================
-- SECCIÓN 3: LOCK TABLE con NOWAIT
-- (Fallo inmediato si el bloqueo no está disponible)
-- ============================================================
-- Objetivo: Mostrar cómo NOWAIT hace que Sesión B falle
-- de inmediato en lugar de quedarse esperando indefinidamente.
-- ============================================================

-- ── SESIÓN A — DBeaver (ejecutar primero) ───────────────────
BEGIN;
LOCK TABLE productos IN ACCESS EXCLUSIVE MODE;
-- Bloqueo total: ninguna otra sesión puede leer ni escribir.
-- Mantener abierta y pasar a Sesión B.


-- ── SESIÓN B — pgAdmin ──────────────────────────────────────
BEGIN;
LOCK TABLE productos IN ACCESS SHARE MODE NOWAIT;
-- RESULTADO ESPERADO:
-- ERROR: could not obtain lock on relation "productos"
-- (no espera — falla de inmediato gracias a NOWAIT)
ROLLBACK;


-- ── SESIÓN A — DBeaver: Liberar ─────────────────────────────
COMMIT;


-- ============================================================
-- SECCIÓN 4: Transacción con SAVEPOINT
-- (Revertir parcialmente sin perder todo el progreso)
-- ============================================================
-- Objetivo: Vender 1 Laptop (operación correcta) e intentar
-- descontar 500 Mouse (error de digitación). Con SAVEPOINT
-- se deshace solo el error, conservando la venta de Laptop.
-- ============================================================

-- ── SESIÓN A — DBeaver ──────────────────────────────────────

-- Restauramos stock de referencia antes del ejemplo
UPDATE productos SET stock = 10 WHERE nombre = 'Laptop';
UPDATE productos SET stock = 50 WHERE nombre = 'Mouse';

BEGIN;

    -- PASO A: Venta correcta — descontamos 1 Laptop
    UPDATE productos SET stock = stock - 1 WHERE nombre = 'Laptop';

    -- PASO B: Punto de control tras la operación correcta
    SAVEPOINT registro_laptop_ok;

    -- PASO C: Error de digitación — intentamos descontar 500 Mouse
    UPDATE productos SET stock = stock - 500 WHERE nombre = 'Mouse';

    -- PASO D: Se detecta el error y se regresa al punto de control.
    --         Esto deshace el descuento del Mouse pero MANTIENE
    --         el descuento de la Laptop.
    ROLLBACK TO SAVEPOINT registro_laptop_ok;

    -- PASO E: Confirmar la transacción solo con el cambio correcto
COMMIT;

-- Resultado esperado:
--  Laptop: stock = 9  (se descontó 1 correctamente)
--  Mouse:  stock = 50 (sin cambios — el error fue revertido)
SELECT * FROM productos;


-- ============================================================
-- SECCIÓN 5: Aislamiento — READ COMMITTED vs SERIALIZABLE
-- (Comportamiento ante cambios externos concurrentes)
-- ============================================================
-- Objetivo: Comparar cómo cada nivel maneja una inserción
-- hecha por Sesión B mientras Sesión A tiene una transacción
-- abierta consultando el stock total.
-- ============================================================

-- ── PARTE A: READ COMMITTED ─────────────────────────────────
-- Sesión A verá datos distintos en dos SELECT dentro
-- de la misma transacción (lectura no repetible).

-- SESIÓN A — DBeaver:
BEGIN TRANSACTION ISOLATION LEVEL READ COMMITTED;
SELECT SUM(stock) AS total_stock FROM productos;
-- Resultado inicial: 59  (Laptop=9 + Mouse=50)


-- SESIÓN B — pgAdmin (ejecutar y hacer COMMIT antes de continuar con A):
BEGIN;
INSERT INTO productos (nombre, stock, precio)
VALUES ('Teclado', 20, 45);
COMMIT;


-- SESIÓN A — DBeaver (segunda consulta, dentro de la misma transacción):
SELECT SUM(stock) AS total_stock FROM productos;
-- RESULTADO: 79  (ahora incluye los 20 del Teclado insertado por Sesión B)
-- Esto es una LECTURA NO REPETIBLE — riesgo de READ COMMITTED.
COMMIT;


-- ── PARTE B: SERIALIZABLE ───────────────────────────────────
-- PostgreSQL detecta la dependencia y aborta para proteger
-- la consistencia lógica.

-- Limpiar el producto insertado en la parte anterior:
DELETE FROM productos WHERE nombre = 'Teclado';

-- SESIÓN A — DBeaver:
BEGIN TRANSACTION ISOLATION LEVEL SERIALIZABLE;
SELECT SUM(stock) AS total_stock FROM productos;
-- Resultado: 59  (instantánea congelada desde este momento)


-- SESIÓN B — pgAdmin (ejecutar y hacer COMMIT antes de continuar con A):
BEGIN;
INSERT INTO productos (nombre, stock, precio)
VALUES ('Teclado', 20, 45);
COMMIT;


-- SESIÓN A — DBeaver: Intenta operar basándose en la instantánea anterior
UPDATE productos SET stock = stock - 1 WHERE nombre = 'Laptop';
COMMIT;
-- RESULTADO ESPERADO:
-- ERROR: could not serialize access due to read/write dependencies
--        among transactions
-- PostgreSQL detecta que Sesión A leyó datos que Sesión B ya modificó
-- y aborta la transacción para garantizar la consistencia.


-- ============================================================
-- FIN DEL SCRIPT
-- ============================================================
