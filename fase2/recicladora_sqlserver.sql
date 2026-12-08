-- =============================================================================
--  PROYECTO FINAL INF-312 — BASE DE DATOS
--  Sistema: RecicladoraSys (gestión de una empresa recicladora)
--  Autor:   Simon Perez Mamani
--  Motor:   SQL Server 2022 o superior (probado en SQL Server 2025 Express)
--
--  Versión en T-SQL del script recicladora.sql (PostgreSQL). Mismo modelo,
--  mismos datos de prueba y las mismas 15 consultas.
--
--  Cómo ejecutarlo:
--    En VS Code (extensión SQL Server / mssql) o en SSMS: abrir este archivo,
--    conectarse al servidor (por ejemplo .\SQLEXPRESS) y ejecutarlo completo.
--    Por consola:
--      sqlcmd -S .\SQLEXPRESS -E -C -b -f 65001 -i recicladora_sqlserver.sql
--
--  El script crea (o vuelve a crear) la base de datos recicladora_inf312.
--  No toca ninguna otra base del servidor.
--
--  Contenido:
--    0. Preparación
--    1. DDL: 15 tablas
--    2. Índices
--    3. Triggers y procedimientos almacenados
--    4. Vistas
--    5. DML: datos de prueba
--    6. Reportes mensuales (generados con un procedimiento)
--    7. Pruebas de integridad (deben fallar a propósito)
--    8. Las 15 consultas requeridas
--    9. Verificación final
--
--  Las fechas de los datos de prueba son RELATIVAS a la fecha actual, para
--  que las consultas de "hoy", "último mes" o "últimos 30 días" siempre
--  devuelvan resultados, sin importar el día en que se ejecute el script.
--
--  Diferencias con la versión PostgreSQL (por cómo funciona SQL Server):
--    - Las PK son IDENTITY. SQL Server no permite modificar una columna
--      IDENTITY, así que ON UPDATE CASCADE no tiene sentido: las FK usan
--      ON UPDATE NO ACTION.
--    - SQL Server rechaza una FK con acción en cascada si hay más de un camino
--      de cascada hacia la misma tabla, o si la FK apunta a su propia tabla.
--      Por eso usuarios.creado_por, tipos_material.propuesto_por y
--      tipos_material.aprobado_por quedan con ON DELETE NO ACTION (en el
--      negocio un usuario nunca se borra: se desactiva).
--    - Los CHECK con expresiones regulares se escriben con LIKE.
--    - Los triggers de T-SQL son por sentencia y usan las tablas inserted y
--      deleted. Las funciones que generan reportes son procedimientos
--      almacenados, porque una función de SQL Server no puede insertar datos.
-- =============================================================================


-- =============================================================================
-- 0. PREPARACIÓN
-- =============================================================================
SET NOCOUNT ON;
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;   -- obligatorio para índices filtrados y columnas calculadas
GO

USE master;
GO

IF DB_ID('recicladora_inf312') IS NOT NULL
BEGIN
    ALTER DATABASE recicladora_inf312 SET SINGLE_USER WITH ROLLBACK IMMEDIATE;
    DROP DATABASE recicladora_inf312;
END;
GO

-- Intercalación UTF-8: los VARCHAR guardan tildes y ñ sin usar NVARCHAR.
CREATE DATABASE recicladora_inf312 COLLATE Latin1_General_100_CI_AS_SC_UTF8;
GO

USE recicladora_inf312;
GO


-- =============================================================================
-- 1. DDL — 15 TABLAS
--    Política de claves foráneas (todas explícitas):
--      ON DELETE NO ACTION cuando el hijo es historial que no debe perderse.
--      ON DELETE CASCADE   cuando el hijo es parte del padre (composición).
--      ON DELETE SET NULL  cuando la referencia es opcional (quién registró).
--      ON UPDATE NO ACTION en todas (las PK IDENTITY no se pueden modificar).
-- =============================================================================

-- 1.1 ROLES: perfiles de acceso (Administrador, Recolector, Empresa afiliada…)
CREATE TABLE roles (
    id          BIGINT IDENTITY(1,1) CONSTRAINT roles_pk PRIMARY KEY,
    nombre      VARCHAR(80)  NOT NULL CONSTRAINT roles_nombre_uq UNIQUE,
    descripcion VARCHAR(255),
    activo      BIT          NOT NULL DEFAULT 1,
    created_at  DATETIME2(0) NOT NULL DEFAULT GETDATE()
);

-- 1.2 PERMISOS: acciones del sistema (ej. recoleccion.crear)
CREATE TABLE permisos (
    id          BIGINT IDENTITY(1,1) CONSTRAINT permisos_pk PRIMARY KEY,
    codigo      VARCHAR(80)  NOT NULL CONSTRAINT permisos_codigo_uq UNIQUE,
    modulo      VARCHAR(50)  NOT NULL,
    descripcion VARCHAR(255),
    -- formato modulo.accion: solo minúsculas y _, con un único punto en medio
    CONSTRAINT permisos_codigo_formato_chk CHECK (
        codigo COLLATE Latin1_General_100_BIN2 NOT LIKE '%[^a-z_.]%'
        AND LEN(codigo) - LEN(REPLACE(codigo, '.', '')) = 1
        AND codigo NOT LIKE '.%' AND codigo NOT LIKE '%.')
);

-- 1.3 ROL_PERMISO: relación muchos a muchos entre roles y permisos
CREATE TABLE rol_permiso (
    rol_id     BIGINT NOT NULL CONSTRAINT rol_permiso_rol_fk     REFERENCES roles (id)    ON DELETE CASCADE ON UPDATE NO ACTION,
    permiso_id BIGINT NOT NULL CONSTRAINT rol_permiso_permiso_fk REFERENCES permisos (id) ON DELETE CASCADE ON UPDATE NO ACTION,
    CONSTRAINT rol_permiso_pk PRIMARY KEY (rol_id, permiso_id)
);

-- 1.4 EMPRESAS_AFILIADAS: clientes que entregan su material reciclable
CREATE TABLE empresas_afiliadas (
    id               BIGINT IDENTITY(1,1) CONSTRAINT empresas_pk PRIMARY KEY,
    razon_social     VARCHAR(150) NOT NULL,
    nit              VARCHAR(20)  NOT NULL CONSTRAINT empresas_nit_uq UNIQUE,
    sector           VARCHAR(80),
    contacto_nombre  VARCHAR(120),
    correo           VARCHAR(150),
    telefono         VARCHAR(30),
    direccion        VARCHAR(255),
    fecha_afiliacion DATE         NOT NULL DEFAULT CAST(GETDATE() AS DATE),
    estado           VARCHAR(12)  NOT NULL DEFAULT 'activa',
    created_at       DATETIME2(0) NOT NULL DEFAULT GETDATE(),
    CONSTRAINT empresas_estado_chk CHECK (estado IN ('activa', 'suspendida', 'inactiva')),
    CONSTRAINT empresas_nit_chk    CHECK (LEN(nit) BETWEEN 6 AND 20 AND nit NOT LIKE '%[^0-9]%')
);

-- 1.5 USUARIOS: personal de la recicladora y cuentas de las empresas.
--     Generalización USUARIO → TRABAJADOR | CUENTA_EMPRESA mapeada en una sola
--     tabla: empresa_id es NULL para trabajadores y obligatorio para cuentas
--     de empresa (lo garantiza el rol asignado).
CREATE TABLE usuarios (
    id                BIGINT IDENTITY(1,1) CONSTRAINT usuarios_pk PRIMARY KEY,
    rol_id            BIGINT       NOT NULL CONSTRAINT usuarios_rol_fk     REFERENCES roles (id)              ON DELETE NO ACTION ON UPDATE NO ACTION,
    empresa_id        BIGINT                CONSTRAINT usuarios_empresa_fk REFERENCES empresas_afiliadas (id) ON DELETE NO ACTION ON UPDATE NO ACTION,
    creado_por        BIGINT                CONSTRAINT usuarios_creador_fk REFERENCES usuarios (id)           ON DELETE NO ACTION ON UPDATE NO ACTION,
    nombres           VARCHAR(100) NOT NULL,
    apellidos         VARCHAR(100) NOT NULL,
    ci                VARCHAR(20)  NOT NULL CONSTRAINT usuarios_ci_uq UNIQUE,
    correo            VARCHAR(150) NOT NULL CONSTRAINT usuarios_correo_uq UNIQUE,
    telefono          VARCHAR(30),
    contrasena_hash   VARCHAR(255) NOT NULL,
    estado            VARCHAR(10)  NOT NULL DEFAULT 'activo',
    intentos_fallidos SMALLINT     NOT NULL DEFAULT 0,
    bloqueado_hasta   DATETIME2(0),
    ultimo_acceso     DATETIME2(0),
    tema_segmento     VARCHAR(10)  NOT NULL DEFAULT 'adultos',
    modo_visual       VARCHAR(10)  NOT NULL DEFAULT 'automatico',
    tamano_fuente     VARCHAR(10)  NOT NULL DEFAULT 'normal',
    contraste         VARCHAR(10)  NOT NULL DEFAULT 'normal',
    created_at        DATETIME2(0) NOT NULL DEFAULT GETDATE(),
    CONSTRAINT usuarios_estado_chk     CHECK (estado IN ('activo', 'bloqueado', 'inactivo')),
    CONSTRAINT usuarios_correo_chk     CHECK (correo COLLATE Latin1_General_100_BIN2 = LOWER(correo) AND correo LIKE '%_@_%._%'),
    CONSTRAINT usuarios_intentos_chk   CHECK (intentos_fallidos BETWEEN 0 AND 10),
    CONSTRAINT usuarios_tema_chk       CHECK (tema_segmento IN ('ninos', 'jovenes', 'adultos')),
    CONSTRAINT usuarios_modo_chk       CHECK (modo_visual IN ('dia', 'noche', 'automatico')),
    CONSTRAINT usuarios_fuente_chk     CHECK (tamano_fuente IN ('normal', 'grande', 'muy_grande')),
    CONSTRAINT usuarios_contraste_chk  CHECK (contraste IN ('normal', 'alto'))
);

-- 1.6 TIPOS_MATERIAL: catálogo (PET, cartón, vidrio…). Un operativo propone
--     y el administrador aprueba.
CREATE TABLE tipos_material (
    id            BIGINT IDENTITY(1,1) CONSTRAINT tipos_material_pk PRIMARY KEY,
    nombre        VARCHAR(80)  NOT NULL CONSTRAINT tipos_material_nombre_uq UNIQUE,
    categoria     VARCHAR(50)  NOT NULL,
    codigo_color  CHAR(7)      NOT NULL,
    es_peligroso  BIT          NOT NULL DEFAULT 0,
    estado        VARCHAR(10)  NOT NULL DEFAULT 'pendiente',
    propuesto_por BIGINT CONSTRAINT tipos_material_propone_fk REFERENCES usuarios (id) ON DELETE NO ACTION ON UPDATE NO ACTION,
    aprobado_por  BIGINT CONSTRAINT tipos_material_aprueba_fk REFERENCES usuarios (id) ON DELETE NO ACTION ON UPDATE NO ACTION,
    created_at    DATETIME2(0) NOT NULL DEFAULT GETDATE(),
    CONSTRAINT tipos_material_color_chk  CHECK (codigo_color LIKE '#[0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f]'),
    CONSTRAINT tipos_material_estado_chk CHECK (estado IN ('pendiente', 'aprobado', 'rechazado'))
);

-- 1.7 PRECIOS_MATERIAL: historial de precios por kilo. vigente_hasta NULL =
--     precio actual.
CREATE TABLE precios_material (
    id               BIGINT IDENTITY(1,1) CONSTRAINT precios_pk PRIMARY KEY,
    tipo_material_id BIGINT        NOT NULL CONSTRAINT precios_material_fk REFERENCES tipos_material (id) ON DELETE CASCADE ON UPDATE NO ACTION,
    precio_kg        NUMERIC(12,4) NOT NULL,
    moneda           CHAR(3)       NOT NULL DEFAULT 'BOB',
    vigente_desde    DATE          NOT NULL DEFAULT CAST(GETDATE() AS DATE),
    vigente_hasta    DATE,
    registrado_por   BIGINT CONSTRAINT precios_usuario_fk REFERENCES usuarios (id) ON DELETE SET NULL ON UPDATE NO ACTION,
    CONSTRAINT precios_precio_chk   CHECK (precio_kg >= 0),
    CONSTRAINT precios_moneda_chk   CHECK (moneda IN ('BOB', 'USD')),
    CONSTRAINT precios_vigencia_chk CHECK (vigente_hasta IS NULL OR vigente_hasta >= vigente_desde)
);

-- 1.8 RECOLECCIONES: visita a una empresa para recoger material.
--     total_kg y total_valor los mantiene un trigger (sección 3).
CREATE TABLE recolecciones (
    id               BIGINT IDENTITY(1,1) CONSTRAINT recolecciones_pk PRIMARY KEY,
    folio            VARCHAR(20)   NOT NULL CONSTRAINT recolecciones_folio_uq UNIQUE,
    empresa_id       BIGINT        NOT NULL CONSTRAINT recolecciones_empresa_fk     REFERENCES empresas_afiliadas (id) ON DELETE NO ACTION ON UPDATE NO ACTION,
    responsable_id   BIGINT        NOT NULL CONSTRAINT recolecciones_responsable_fk REFERENCES usuarios (id)           ON DELETE NO ACTION ON UPDATE NO ACTION,
    vehiculo         VARCHAR(50),
    fecha_programada DATE          NOT NULL,
    hora_inicio      DATETIME2(0),
    hora_fin         DATETIME2(0),
    direccion_recojo VARCHAR(255),
    latitud          NUMERIC(10,7),
    longitud         NUMERIC(10,7),
    estado           VARCHAR(12)   NOT NULL DEFAULT 'programada',
    total_kg         NUMERIC(12,3) NOT NULL DEFAULT 0,
    total_valor      NUMERIC(14,2) NOT NULL DEFAULT 0,
    observaciones    VARCHAR(MAX),
    created_at       DATETIME2(0)  NOT NULL DEFAULT GETDATE(),
    CONSTRAINT recolecciones_folio_chk     CHECK (folio LIKE 'REC-[0-9][0-9][0-9][0-9]-[0-9][0-9][0-9][0-9][0-9][0-9]'),
    CONSTRAINT recolecciones_estado_chk    CHECK (estado IN ('programada', 'en_ruta', 'completada', 'cancelada')),
    CONSTRAINT recolecciones_horas_chk     CHECK (hora_fin IS NULL OR hora_inicio IS NULL OR hora_fin >= hora_inicio),
    CONSTRAINT recolecciones_latitud_chk   CHECK (latitud  IS NULL OR latitud  BETWEEN -90  AND 90),
    CONSTRAINT recolecciones_longitud_chk  CHECK (longitud IS NULL OR longitud BETWEEN -180 AND 180),
    CONSTRAINT recolecciones_totales_chk   CHECK (total_kg >= 0 AND total_valor >= 0),
    CONSTRAINT recolecciones_ubicacion_chk CHECK (direccion_recojo IS NOT NULL OR (latitud IS NOT NULL AND longitud IS NOT NULL)),
    -- Una recolección completada debe tener hora de inicio y de fin.
    CONSTRAINT recolecciones_completada_chk CHECK (estado <> 'completada' OR (hora_inicio IS NOT NULL AND hora_fin IS NOT NULL))
);

-- 1.9 RECOLECCION_DETALLES: materiales pesados en una recolección
--     (composición: no existen sin su recolección).
CREATE TABLE recoleccion_detalles (
    id                 BIGINT IDENTITY(1,1) CONSTRAINT detalles_pk PRIMARY KEY,
    recoleccion_id     BIGINT        NOT NULL CONSTRAINT detalles_recoleccion_fk REFERENCES recolecciones (id)  ON DELETE CASCADE   ON UPDATE NO ACTION,
    tipo_material_id   BIGINT        NOT NULL CONSTRAINT detalles_material_fk    REFERENCES tipos_material (id) ON DELETE NO ACTION ON UPDATE NO ACTION,
    peso_kg            NUMERIC(12,3) NOT NULL,
    cantidad_unidades  INT,
    estado_material    VARCHAR(12)   NOT NULL,
    -- Precio "congelado" al momento de la recolección: si el precio cambia
    -- después, el valor histórico no se altera.
    precio_kg_aplicado NUMERIC(12,4) NOT NULL,
    valor_total        AS CAST(peso_kg * precio_kg_aplicado AS NUMERIC(16,4)) PERSISTED,
    CONSTRAINT detalles_material_unico_uq UNIQUE (recoleccion_id, tipo_material_id),
    CONSTRAINT detalles_peso_chk     CHECK (peso_kg > 0),
    CONSTRAINT detalles_precio_chk   CHECK (precio_kg_aplicado >= 0),
    CONSTRAINT detalles_unidades_chk CHECK (cantidad_unidades IS NULL OR cantidad_unidades >= 0),
    CONSTRAINT detalles_estado_chk   CHECK (estado_material IN ('limpio', 'contaminado', 'mixto'))
);

-- 1.10 LIMPIEZAS: tareas de limpieza registradas por el personal.
--      hora_fin NULL = tarea pendiente.
CREATE TABLE limpiezas (
    id                   BIGINT IDENTITY(1,1) CONSTRAINT limpiezas_pk PRIMARY KEY,
    usuario_id           BIGINT       NOT NULL CONSTRAINT limpiezas_usuario_fk REFERENCES usuarios (id) ON DELETE NO ACTION ON UPDATE NO ACTION,
    area                 VARCHAR(20)  NOT NULL,
    tipo_tarea           VARCHAR(20)  NOT NULL,
    fecha                DATE         NOT NULL DEFAULT CAST(GETDATE() AS DATE),
    hora_inicio          TIME(0)      NOT NULL,
    hora_fin             TIME(0),
    productos_utilizados VARCHAR(MAX),
    epp_verificado       BIT          NOT NULL DEFAULT 0,
    observaciones        VARCHAR(MAX),
    created_at           DATETIME2(0) NOT NULL DEFAULT GETDATE(),
    CONSTRAINT limpiezas_area_chk  CHECK (area IN ('planta', 'patio', 'centro_acopio', 'vehiculos', 'oficinas', 'banos', 'zona_clasificacion')),
    CONSTRAINT limpiezas_tarea_chk CHECK (tipo_tarea IN ('barrido', 'lavado', 'desinfeccion', 'desengrase', 'retiro_residuos')),
    CONSTRAINT limpiezas_horas_chk CHECK (hora_fin IS NULL OR hora_fin > hora_inicio)
);

-- 1.11 PAGOS: cobros a las empresas afiliadas (pasarela simulada).
CREATE TABLE pagos (
    id                     BIGINT IDENTITY(1,1) CONSTRAINT pagos_pk PRIMARY KEY,
    empresa_id             BIGINT        NOT NULL CONSTRAINT pagos_empresa_fk     REFERENCES empresas_afiliadas (id) ON DELETE NO ACTION ON UPDATE NO ACTION,
    recoleccion_id         BIGINT                 CONSTRAINT pagos_recoleccion_fk REFERENCES recolecciones (id)      ON DELETE SET NULL  ON UPDATE NO ACTION,
    concepto               VARCHAR(25)   NOT NULL,
    monto                  NUMERIC(14,2) NOT NULL,
    moneda                 CHAR(3)       NOT NULL DEFAULT 'BOB',
    metodo                 VARCHAR(15)   NOT NULL,
    pasarela               VARCHAR(30)   NOT NULL DEFAULT 'simulada',
    -- Un intento de pago = una referencia: evita cobrar dos veces.
    referencia_transaccion VARCHAR(64)   NOT NULL CONSTRAINT pagos_referencia_uq UNIQUE,
    estado                 VARCHAR(12)   NOT NULL DEFAULT 'pendiente',
    respuesta_pasarela     JSON,
    fecha_pago             DATETIME2(0),
    created_at             DATETIME2(0)  NOT NULL DEFAULT GETDATE(),
    CONSTRAINT pagos_concepto_chk CHECK (concepto IN ('afiliacion', 'mensualidad', 'servicio_recoleccion')),
    CONSTRAINT pagos_metodo_chk   CHECK (metodo IN ('tarjeta', 'transferencia', 'qr')),
    CONSTRAINT pagos_estado_chk   CHECK (estado IN ('pendiente', 'aprobado', 'rechazado', 'reembolsado')),
    CONSTRAINT pagos_monto_chk    CHECK (monto > 0),
    -- Solo un pago por "servicio de recolección" puede apuntar a una recolección.
    CONSTRAINT pagos_recoleccion_concepto_chk CHECK (recoleccion_id IS NULL OR concepto = 'servicio_recoleccion'),
    -- Un pago aprobado o reembolsado tiene fecha de pago.
    CONSTRAINT pagos_fecha_chk    CHECK (estado NOT IN ('aprobado', 'reembolsado') OR fecha_pago IS NOT NULL)
);

-- 1.12 REPORTES_MENSUALES: resumen inmutable de un mes.
--      empresa_id NULL = reporte general de toda la recicladora.
CREATE TABLE reportes_mensuales (
    id                  BIGINT IDENTITY(1,1) CONSTRAINT reportes_pk PRIMARY KEY,
    anio                SMALLINT      NOT NULL,
    mes                 SMALLINT      NOT NULL,
    empresa_id          BIGINT CONSTRAINT reportes_empresa_fk REFERENCES empresas_afiliadas (id) ON DELETE NO ACTION ON UPDATE NO ACTION,
    total_recolecciones INT           NOT NULL DEFAULT 0,
    total_kg            NUMERIC(14,3) NOT NULL DEFAULT 0,
    total_valor         NUMERIC(16,2) NOT NULL DEFAULT 0,
    tasa_reciclaje      NUMERIC(5,2)  NOT NULL DEFAULT 0,
    generado_por        BIGINT CONSTRAINT reportes_usuario_fk REFERENCES usuarios (id) ON DELETE SET NULL ON UPDATE NO ACTION,
    generado_at         DATETIME2(0)  NOT NULL DEFAULT GETDATE(),
    CONSTRAINT reportes_anio_chk    CHECK (anio BETWEEN 2000 AND 2100),
    CONSTRAINT reportes_mes_chk     CHECK (mes BETWEEN 1 AND 12),
    CONSTRAINT reportes_tasa_chk    CHECK (tasa_reciclaje BETWEEN 0 AND 100),
    CONSTRAINT reportes_totales_chk CHECK (total_recolecciones >= 0 AND total_kg >= 0 AND total_valor >= 0)
);

-- 1.13 REPORTE_DETALLES: kilos y valor por material de cada reporte
--      (composición).
CREATE TABLE reporte_detalles (
    id               BIGINT IDENTITY(1,1) CONSTRAINT reporte_detalles_pk PRIMARY KEY,
    reporte_id       BIGINT        NOT NULL CONSTRAINT reporte_detalles_reporte_fk  REFERENCES reportes_mensuales (id) ON DELETE CASCADE   ON UPDATE NO ACTION,
    tipo_material_id BIGINT        NOT NULL CONSTRAINT reporte_detalles_material_fk REFERENCES tipos_material (id)     ON DELETE NO ACTION ON UPDATE NO ACTION,
    peso_kg          NUMERIC(14,3) NOT NULL,
    porcentaje       NUMERIC(5,2)  NOT NULL,
    valor            NUMERIC(16,2) NOT NULL,
    CONSTRAINT reporte_detalles_uq          UNIQUE (reporte_id, tipo_material_id),
    CONSTRAINT reporte_detalles_valores_chk CHECK (peso_kg >= 0 AND valor >= 0 AND porcentaje BETWEEN 0 AND 100)
);

-- 1.14 AUDITORIA: bitácora de solo inserción (un trigger impide UPDATE y DELETE).
CREATE TABLE auditoria (
    id               BIGINT IDENTITY(1,1) CONSTRAINT auditoria_pk PRIMARY KEY,
    tipo_evento      VARCHAR(20)  NOT NULL,
    usuario_id       BIGINT CONSTRAINT auditoria_usuario_fk REFERENCES usuarios (id) ON DELETE NO ACTION ON UPDATE NO ACTION,
    correo_intentado VARCHAR(150),
    modulo           VARCHAR(50),
    tabla_afectada   VARCHAR(60),
    registro_id      BIGINT,
    metodo_http      VARCHAR(10),
    ruta             VARCHAR(500),
    codigo_respuesta SMALLINT,
    ip               VARCHAR(45),          -- IPv4 o IPv6 en texto
    user_agent       VARCHAR(MAX),
    datos_previos    JSON,
    datos_nuevos     JSON,
    created_at       DATETIME2(0) NOT NULL DEFAULT GETDATE(),
    CONSTRAINT auditoria_tipo_chk   CHECK (tipo_evento IN ('login_exitoso', 'login_fallido', 'logout', 'bloqueo', 'acceso_denegado',
                                                           'crear', 'actualizar', 'eliminar', 'pago', 'trafico')),
    CONSTRAINT auditoria_codigo_chk CHECK (codigo_respuesta IS NULL OR codigo_respuesta BETWEEN 100 AND 599)
);

-- 1.15 SESIONES: tokens de acceso a la API (se guarda solo el hash SHA-256).
CREATE TABLE sesiones (
    id           BIGINT IDENTITY(1,1) CONSTRAINT sesiones_pk PRIMARY KEY,
    usuario_id   BIGINT       NOT NULL CONSTRAINT sesiones_usuario_fk REFERENCES usuarios (id) ON DELETE CASCADE ON UPDATE NO ACTION,
    nombre       VARCHAR(100) NOT NULL DEFAULT 'spa',
    token_hash   CHAR(64)     NOT NULL CONSTRAINT sesiones_token_uq UNIQUE,
    habilidades  VARCHAR(MAX) NOT NULL DEFAULT '["*"]',
    ultimo_uso   DATETIME2(0),
    expira_en    DATETIME2(0) NOT NULL,
    created_at   DATETIME2(0) NOT NULL DEFAULT GETDATE(),
    CONSTRAINT sesiones_hash_chk   CHECK (token_hash COLLATE Latin1_General_100_BIN2 NOT LIKE '%[^0-9a-f]%'),
    CONSTRAINT sesiones_expira_chk CHECK (expira_en > created_at)
);
GO


-- =============================================================================
-- 2. ÍNDICES (columnas de búsqueda, filtro y unión frecuentes)
--    Las PK y las columnas UNIQUE ya tienen índice automático.
-- =============================================================================
CREATE INDEX usuarios_rol_idx                 ON usuarios (rol_id);
CREATE INDEX usuarios_empresa_idx             ON usuarios (empresa_id);
CREATE INDEX usuarios_apellidos_idx           ON usuarios (apellidos, nombres);
CREATE INDEX empresas_estado_idx              ON empresas_afiliadas (estado);
CREATE INDEX tipos_material_estado_idx        ON tipos_material (estado);
CREATE INDEX precios_material_vigencia_idx    ON precios_material (tipo_material_id, vigente_desde);
CREATE INDEX recolecciones_empresa_fecha_idx  ON recolecciones (empresa_id, fecha_programada);
CREATE INDEX recolecciones_resp_fecha_idx     ON recolecciones (responsable_id, fecha_programada);
CREATE INDEX recolecciones_fecha_estado_idx   ON recolecciones (fecha_programada, estado);
CREATE INDEX detalles_material_idx            ON recoleccion_detalles (tipo_material_id);
CREATE INDEX limpiezas_usuario_fecha_idx      ON limpiezas (usuario_id, fecha);
CREATE INDEX pagos_empresa_estado_idx         ON pagos (empresa_id, estado);
CREATE INDEX pagos_recoleccion_idx            ON pagos (recoleccion_id);
CREATE INDEX reporte_detalles_material_idx    ON reporte_detalles (tipo_material_id);
CREATE INDEX auditoria_usuario_fecha_idx      ON auditoria (usuario_id, created_at);
CREATE INDEX auditoria_tipo_fecha_idx         ON auditoria (tipo_evento, created_at);
CREATE INDEX sesiones_usuario_idx             ON sesiones (usuario_id);
CREATE INDEX sesiones_expira_idx              ON sesiones (expira_en);

-- Índices únicos FILTRADOS: un solo reporte general por mes y uno por
-- empresa y mes (un UNIQUE normal no sirve porque empresa_id puede ser NULL).
CREATE UNIQUE INDEX reportes_general_uq ON reportes_mensuales (anio, mes)             WHERE empresa_id IS NULL;
CREATE UNIQUE INDEX reportes_empresa_uq ON reportes_mensuales (anio, mes, empresa_id) WHERE empresa_id IS NOT NULL;

-- Un material solo puede tener UN precio vigente a la vez.
CREATE UNIQUE INDEX precios_un_vigente_uq ON precios_material (tipo_material_id) WHERE vigente_hasta IS NULL;
GO


-- =============================================================================
-- 3. TRIGGERS Y PROCEDIMIENTOS ALMACENADOS
-- =============================================================================

-- 3.1 Totales de una recolección = suma de sus detalles. Se recalculan las
--     recolecciones tocadas por la sentencia (filas de inserted y deleted).
CREATE TRIGGER trg_detalles_totales
ON recoleccion_detalles
AFTER INSERT, UPDATE, DELETE
AS
BEGIN
    SET NOCOUNT ON;
    UPDATE r
       SET total_kg    = COALESCE(t.kg, 0),
           total_valor = ROUND(COALESCE(t.valor, 0), 2)
      FROM recolecciones r
     OUTER APPLY (SELECT SUM(d.peso_kg) AS kg, SUM(d.valor_total) AS valor
                    FROM recoleccion_detalles d
                   WHERE d.recoleccion_id = r.id) t
     WHERE r.id IN (SELECT recoleccion_id FROM inserted
                    UNION
                    SELECT recoleccion_id FROM deleted);
END;
GO

-- 3.2 Regla de negocio: no se puede COMPLETAR una recolección sin materiales.
CREATE TRIGGER trg_validar_completar
ON recolecciones
AFTER UPDATE
AS
BEGIN
    SET NOCOUNT ON;
    IF NOT UPDATE(estado) RETURN;

    DECLARE @folio VARCHAR(20);
    SELECT TOP 1 @folio = i.folio
      FROM inserted i
      JOIN deleted d ON d.id = i.id
     WHERE i.estado = 'completada' AND d.estado <> 'completada'
       AND NOT EXISTS (SELECT 1 FROM recoleccion_detalles x WHERE x.recoleccion_id = i.id);

    IF @folio IS NOT NULL
    BEGIN
        DECLARE @msg NVARCHAR(200) = CONCAT(N'La recolección ', @folio, N' no tiene materiales registrados: no se puede completar');
        THROW 50001, @msg, 1;
    END;
END;
GO

-- 3.3 La auditoría es de solo inserción.
CREATE TRIGGER trg_auditoria_inmutable
ON auditoria
INSTEAD OF UPDATE, DELETE
AS
BEGIN
    DECLARE @op NVARCHAR(10) = CASE WHEN EXISTS (SELECT 1 FROM inserted) THEN N'UPDATE' ELSE N'DELETE' END;
    DECLARE @msg NVARCHAR(200) = CONCAT(N'La tabla auditoria es de solo inserción (operación ', @op, N' rechazada)');
    THROW 50002, @msg, 1;
END;
GO

-- 3.4 Genera UN reporte mensual (general si @empresa es NULL) con su detalle
--     por material. Devuelve el id del reporte creado en @id.
--     tasa_reciclaje = kg limpios o mixtos / kg totales × 100
--     (el material contaminado no se considera recuperado).
CREATE PROCEDURE sp_generar_reporte
    @anio    INT,
    @mes     INT,
    @empresa BIGINT = NULL,
    @usuario BIGINT = NULL,
    @id      BIGINT = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @desde DATE = DATEFROMPARTS(@anio, @mes, 1);
    DECLARE @hasta DATE = DATEADD(MONTH, 1, @desde);

    INSERT INTO reportes_mensuales (anio, mes, empresa_id, total_recolecciones, total_kg, total_valor, tasa_reciclaje, generado_por)
    SELECT @anio, @mes, @empresa,
           COUNT(DISTINCT r.id),
           COALESCE(SUM(d.peso_kg), 0),
           COALESCE(ROUND(SUM(d.valor_total), 2), 0),
           COALESCE(ROUND(SUM(CASE WHEN d.estado_material IN ('limpio', 'mixto') THEN d.peso_kg END) * 100
                          / NULLIF(SUM(d.peso_kg), 0), 2), 0),
           @usuario
      FROM recolecciones r
      LEFT JOIN recoleccion_detalles d ON d.recoleccion_id = r.id
     WHERE r.estado = 'completada'
       AND r.fecha_programada >= @desde AND r.fecha_programada < @hasta
       AND (@empresa IS NULL OR r.empresa_id = @empresa);

    SET @id = SCOPE_IDENTITY();

    INSERT INTO reporte_detalles (reporte_id, tipo_material_id, peso_kg, porcentaje, valor)
    SELECT @id, d.tipo_material_id,
           SUM(d.peso_kg),
           ROUND(SUM(d.peso_kg) * 100 / SUM(SUM(d.peso_kg)) OVER (), 2),
           ROUND(SUM(d.valor_total), 2)
      FROM recolecciones r
      JOIN recoleccion_detalles d ON d.recoleccion_id = r.id
     WHERE r.estado = 'completada'
       AND r.fecha_programada >= @desde AND r.fecha_programada < @hasta
       AND (@empresa IS NULL OR r.empresa_id = @empresa)
     GROUP BY d.tipo_material_id;
END;
GO

-- 3.5 Genera todos los reportes de un mes: el general y uno por cada empresa
--     que tuvo recolecciones completadas. Devuelve cuántos creó en @total.
CREATE PROCEDURE sp_generar_reportes_mes
    @anio    INT,
    @mes     INT,
    @usuario BIGINT = NULL,
    @total   INT = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM reportes_mensuales WHERE anio = @anio AND mes = @mes AND empresa_id IS NULL)
    BEGIN
        DECLARE @msg NVARCHAR(200) = CONCAT(N'El reporte de ', @mes, N'/', @anio, N' ya existe: los reportes son inmutables');
        THROW 50003, @msg, 1;
    END;

    DECLARE @desde DATE = DATEFROMPARTS(@anio, @mes, 1);
    DECLARE @empresa BIGINT;

    BEGIN TRANSACTION;
        EXEC sp_generar_reporte @anio, @mes, NULL, @usuario;
        SET @total = 1;

        DECLARE empresas_cur CURSOR LOCAL FAST_FORWARD FOR
            SELECT DISTINCT empresa_id
              FROM recolecciones
             WHERE estado = 'completada'
               AND fecha_programada >= @desde
               AND fecha_programada <  DATEADD(MONTH, 1, @desde)
             ORDER BY empresa_id;
        OPEN empresas_cur;
        FETCH NEXT FROM empresas_cur INTO @empresa;
        WHILE @@FETCH_STATUS = 0
        BEGIN
            EXEC sp_generar_reporte @anio, @mes, @empresa, @usuario;
            SET @total += 1;
            FETCH NEXT FROM empresas_cur INTO @empresa;
        END;
        CLOSE empresas_cur;
        DEALLOCATE empresas_cur;
    COMMIT;
END;
GO


-- =============================================================================
-- 4. VISTAS
-- =============================================================================

-- 4.1 Precio vigente de cada material aprobado (lo usan las pantallas de
--     registro de pesos y varias consultas).
CREATE VIEW v_precio_vigente AS
SELECT m.id   AS tipo_material_id,
       m.nombre,
       m.categoria,
       m.es_peligroso,
       p.precio_kg,
       p.moneda,
       p.vigente_desde
  FROM tipos_material m
  JOIN precios_material p ON p.tipo_material_id = m.id
 WHERE m.estado = 'aprobado'
   AND p.vigente_desde <= CAST(GETDATE() AS DATE)
   AND (p.vigente_hasta IS NULL OR p.vigente_hasta >= CAST(GETDATE() AS DATE));
GO

-- 4.2 Historial de recolecciones por empresa, con los materiales en una
--     sola columna (panel de la empresa).
CREATE VIEW v_historial_empresa AS
SELECT e.id   AS empresa_id,
       e.razon_social,
       e.nit,
       r.folio,
       r.fecha_programada,
       r.estado,
       CONCAT(u.nombres, ' ', u.apellidos) AS responsable,
       r.total_kg,
       r.total_valor,
       COALESCE(STRING_AGG(CONCAT(m.nombre, ' (', d.peso_kg, ' kg)'), ', ')
                    WITHIN GROUP (ORDER BY d.peso_kg DESC), '—') AS materiales
  FROM recolecciones r
  JOIN empresas_afiliadas e ON e.id = r.empresa_id
  JOIN usuarios u           ON u.id = r.responsable_id
  LEFT JOIN recoleccion_detalles d ON d.recoleccion_id = r.id
  LEFT JOIN tipos_material m       ON m.id = d.tipo_material_id
 GROUP BY e.id, e.razon_social, e.nit, r.id, r.folio, r.fecha_programada, r.estado, u.nombres, u.apellidos, r.total_kg, r.total_valor;
GO

-- 4.3 Pagos pendientes con su antigüedad (cobranza).
CREATE VIEW v_pagos_pendientes AS
SELECT p.id AS pago_id,
       e.razon_social,
       e.estado AS estado_empresa,
       e.contacto_nombre,
       e.telefono,
       p.concepto,
       p.monto,
       p.moneda,
       CAST(p.created_at AS DATE)                                          AS fecha_registro,
       DATEDIFF(DAY, CAST(p.created_at AS DATE), CAST(GETDATE() AS DATE))  AS dias_pendiente,
       CASE WHEN DATEDIFF(DAY, CAST(p.created_at AS DATE), CAST(GETDATE() AS DATE)) > 15
            THEN 'VENCIDO' ELSE 'al día' END                               AS situacion
  FROM pagos p
  JOIN empresas_afiliadas e ON e.id = p.empresa_id
 WHERE p.estado = 'pendiente';
GO

-- 4.4 Limpiezas que requieren atención del encargado de higiene: sin cerrar
--     o sin verificación del equipo de protección (EPP).
CREATE VIEW v_limpiezas_pendientes AS
SELECT l.id AS limpieza_id,
       l.fecha,
       l.area,
       l.tipo_tarea,
       CONCAT(u.nombres, ' ', u.apellidos) AS operario,
       r.nombre AS rol,
       l.hora_inicio,
       l.hora_fin,
       l.epp_verificado,
       CASE
           WHEN l.hora_fin IS NULL AND l.epp_verificado = 0 THEN 'Sin cerrar y sin EPP'
           WHEN l.hora_fin IS NULL                          THEN 'Sin cerrar'
           ELSE 'Sin verificación de EPP'
       END AS motivo
  FROM limpiezas l
  JOIN usuarios u ON u.id = l.usuario_id
  JOIN roles r    ON r.id = u.rol_id
 WHERE l.hora_fin IS NULL OR l.epp_verificado = 0;
GO


-- =============================================================================
-- 5. DML — DATOS DE PRUEBA
--    Volumen: 13 roles, 31 permisos, 15 empresas, 18 usuarios, 20 materiales,
--    32 recolecciones (3 en curso hoy) con 62 detalles, 20 pagos,
--    13 limpiezas.
--    Casos límite incluidos: empresa suspendida, inactiva y sin recolecciones;
--    material pendiente, rechazado y aprobado sin precio vigente; recolector
--    sin trabajo en 30 días; usuarios bloqueado e inactivo; pagos pendiente,
--    vencido, rechazado y reembolsado; limpiezas sin cerrar y sin EPP.
--    @hoy y @ahora son la fecha y la hora en que se ejecuta el script.
-- =============================================================================
DECLARE @hoy   DATE         = CAST(GETDATE() AS DATE);
DECLARE @ahora DATETIME2(0) = GETDATE();

-- 5.1 Roles ------------------------------------------------------------------
SET IDENTITY_INSERT roles ON;
INSERT INTO roles (id, nombre, descripcion) VALUES
 ( 1, 'Administrador del sistema',               'Control total del sistema'),
 ( 2, 'Supervisor de operaciones',               'Programa y supervisa recolecciones y limpiezas'),
 ( 3, 'Recolector',                              'Ejecuta las recolecciones asignadas y registra pesos'),
 ( 4, 'Conductor',                               'Conduce el vehículo de recolección'),
 ( 5, 'Ayudante de recolección',                 'Apoya en la carga del material'),
 ( 6, 'Operario de pesaje',                      'Pesa el material recolectado'),
 ( 7, 'Operario de clasificación',               'Clasifica el material por tipo'),
 ( 8, 'Operario de prensado y enfardado',        'Prensa y enfarda el material'),
 ( 9, 'Operario de limpieza de planta',          'Limpieza de la planta'),
 (10, 'Operario de limpieza de vehículos',       'Limpieza de vehículos'),
 (11, 'Operario de limpieza de centro de acopio','Limpieza del centro de acopio'),
 (12, 'Encargado de higiene y seguridad',        'Supervisa la limpieza y el uso de EPP'),
 (13, 'Empresa afiliada',                        'Cliente: consulta su panel y paga sus servicios');
SET IDENTITY_INSERT roles OFF;

-- 5.2 Permisos ---------------------------------------------------------------
INSERT INTO permisos (codigo, modulo, descripcion) VALUES
 ('dashboard.admin',        'dashboard',     'Ver el panel general del administrador'),
 ('dashboard.empresa',      'dashboard',     'Ver el panel de la empresa afiliada (solo sus datos)'),
 ('dashboard.operativo',    'dashboard',     'Ver el panel del día del personal operativo'),
 ('rol.ver',                'roles',         'Ver roles y permisos'),
 ('rol.gestionar',          'roles',         'Crear, editar, desactivar roles y asignar permisos'),
 ('personal.ver',           'personal',      'Ver el listado de personal'),
 ('personal.gestionar',     'personal',      'Registrar, editar, bloquear y desactivar personal'),
 ('empresa.ver',            'empresas',      'Ver empresas afiliadas'),
 ('empresa.gestionar',      'empresas',      'Crear, editar y cambiar estado de empresas afiliadas'),
 ('material.ver',           'materiales',    'Ver el catálogo de materiales'),
 ('material.proponer',      'materiales',    'Proponer un tipo de material nuevo'),
 ('material.aprobar',       'materiales',    'Aprobar o rechazar materiales propuestos'),
 ('precio.ver',             'materiales',    'Ver precios por kilo'),
 ('precio.gestionar',       'materiales',    'Registrar precios por kilo'),
 ('recoleccion.ver_todas',  'recolecciones', 'Ver todas las recolecciones'),
 ('recoleccion.ver_propias','recolecciones', 'Ver solo las recolecciones propias'),
 ('recoleccion.crear',      'recolecciones', 'Programar recolecciones'),
 ('recoleccion.ejecutar',   'recolecciones', 'Iniciar, registrar pesos y completar recolecciones'),
 ('recoleccion.cancelar',   'recolecciones', 'Cancelar recolecciones'),
 ('limpieza.ver_todas',     'limpiezas',     'Ver todas las limpiezas'),
 ('limpieza.registrar',     'limpiezas',     'Registrar y cerrar sus propias limpiezas'),
 ('pago.ver_todos',         'pagos',         'Ver todos los pagos'),
 ('pago.ver_propios',       'pagos',         'Ver los pagos de su empresa'),
 ('pago.crear',             'pagos',         'Crear un pago o cobro'),
 ('pago.pagar',             'pagos',         'Procesar un pago con la pasarela'),
 ('pago.reembolsar',        'pagos',         'Reembolsar pagos aprobados'),
 ('reporte.ver_general',    'reportes',      'Ver reportes mensuales generales y de todas las empresas'),
 ('reporte.ver_propio',     'reportes',      'Ver reportes mensuales de su empresa'),
 ('reporte.generar',        'reportes',      'Regenerar el reporte del mes en curso'),
 ('reporte.exportar',       'reportes',      'Exportar reportes a PDF o CSV'),
 ('auditoria.ver',          'auditoria',     'Consultar la bitácora de auditoría');

-- 5.3 Rol ↔ permiso -----------------------------------------------------------
-- Administrador: todos los permisos.
INSERT INTO rol_permiso (rol_id, permiso_id)
SELECT 1, id FROM permisos;

-- Permisos comunes a todo el personal operativo (roles 2 a 12).
INSERT INTO rol_permiso (rol_id, permiso_id)
SELECT r.value, p.id
  FROM GENERATE_SERIES(2, 12) AS r
 CROSS JOIN permisos p
 WHERE p.codigo IN ('dashboard.operativo', 'material.ver', 'material.proponer');

-- Permisos propios de cada rol.
INSERT INTO rol_permiso (rol_id, permiso_id)
SELECT v.rol_id, p.id
  FROM (VALUES
        (2, 'personal.ver'), (2, 'empresa.ver'), (2, 'precio.ver'), (2, 'recoleccion.ver_todas'),
        (2, 'recoleccion.crear'), (2, 'recoleccion.ejecutar'), (2, 'recoleccion.cancelar'),
        (2, 'limpieza.ver_todas'), (2, 'reporte.ver_general'),
        (3, 'recoleccion.ver_propias'), (3, 'recoleccion.ejecutar'),
        (4, 'recoleccion.ver_propias'), (4, 'recoleccion.ejecutar'),
        (5, 'recoleccion.ver_propias'),
        (6, 'recoleccion.ver_propias'), (6, 'recoleccion.ejecutar'),
        (7, 'recoleccion.ver_propias'),
        (9, 'limpieza.registrar'), (10, 'limpieza.registrar'), (11, 'limpieza.registrar'),
        (12, 'limpieza.registrar'), (12, 'limpieza.ver_todas'),
        (13, 'dashboard.empresa'), (13, 'recoleccion.ver_propias'), (13, 'pago.ver_propios'),
        (13, 'pago.crear'), (13, 'pago.pagar'), (13, 'reporte.ver_propio')
       ) AS v(rol_id, codigo)
  JOIN permisos p ON p.codigo = v.codigo;

-- 5.4 Empresas afiliadas (15) -------------------------------------------------
SET IDENTITY_INSERT empresas_afiliadas ON;
INSERT INTO empresas_afiliadas (id, razon_social, nit, sector, contacto_nombre, correo, telefono, direccion, fecha_afiliacion, estado) VALUES
 ( 1, 'Distribuidora Andino S.A.',     '1023456021', 'Comercio mayorista',     'Gabriela Antelo',   'compras@andino.bo',          '33445566', 'Av. Banzer 4to anillo #1520',            DATEADD(DAY, -400, @hoy), 'activa'),
 ( 2, 'Colegio San Andrés',            '1023456022', 'Educación',              'Hno. Ramiro Vaca',  'administracion@sanandres.bo','33441122', 'Calle Sucre #250, zona Centro',          DATEADD(DAY, -380, @hoy), 'activa'),
 ( 3, 'Clínica Santa Teresa',          '1023456023', 'Salud',                  'Dra. Silvia Roca',  'logistica@santateresa.bo',   '33557788', 'Av. Irala #480',                         DATEADD(DAY, -360, @hoy), 'activa'),
 ( 4, 'Hotel Palmeras del Oriente',    '1023456024', 'Hotelería',              'Marco Justiniano',  'gerencia@palmeras.bo',       '33669900', 'Av. San Martín #1100, Equipetrol',       DATEADD(DAY, -300, @hoy), 'activa'),
 ( 5, 'Embotelladora Guapay S.R.L.',   '1023456025', 'Industria de bebidas',   'Ing. Hugo Salvatierra','planta@guapay.bo',        '33771234', 'Parque Industrial, manzana 7',           DATEADD(DAY, -350, @hoy), 'activa'),
 ( 6, 'Supermercado Doña Chepita',     '1023456026', 'Comercio minorista',     'Josefa Paz',        'chepita@supermercado.bo',    '33224455', 'Av. Alemana 3er anillo #900',            DATEADD(DAY, -250, @hoy), 'activa'),
 ( 7, 'Instituto Técnico Piraí',       '1023456027', 'Educación',              'Lic. Óscar Moreno', 'secretaria@itpirai.bo',      '33558899', 'Av. Piraí #2200',                        DATEADD(DAY, -200, @hoy), 'activa'),
 ( 8, 'Restaurante Sabor Camba',       '1023456028', 'Gastronomía',            'Carmen Ribera',     'contacto@saborcamba.bo',     '77011223', 'Calle Libertad #75',                     DATEADD(DAY, -180, @hoy), 'activa'),
 ( 9, 'Imprenta Gráfica Oriental',     '1023456029', 'Imprenta',               'Fernando Aguilera', 'ventas@graficaoriental.bo',  '33336677', 'Av. Grigotá #3300',                      DATEADD(DAY, -170, @hoy), 'activa'),
 (10, 'Constructora Cañoto Ltda.',     '1023456030', 'Construcción',           'Arq. Mónica Peña',  'obras@canoto.bo',            '33998877', 'Av. Cañoto #560',                        DATEADD(DAY, -150, @hoy), 'activa'),
 (11, 'Farmacia Bienestar',            '1023456031', 'Salud',                  'Bruno Ortiz',       'farmacia@bienestar.bo',      '77022334', 'Av. Mutualista #140',                    DATEADD(DAY,  -60, @hoy), 'activa'),
 (12, 'Mueblería Cedro Real',          '1023456032', 'Manufactura',            'Teresa Rivero',     'ventas@cedroreal.bo',        '33115599', 'Carretera al Norte km 9',                DATEADD(DAY,  -45, @hoy), 'activa'),
 (13, 'Condominio Las Palmas',         '1023456033', 'Residencial',            'Adm. Pablo Soria',  'admin@laspalmas.bo',         '77033445', 'Av. Beni 5to anillo, condominio 3',      DATEADD(DAY,   -5, @hoy), 'activa'),
 (14, 'Taller Mecánico El Pistón',     '1023456034', 'Servicios automotrices', 'Edwin Choque',      'elpiston@taller.bo',         '77044556', 'Av. Virgen de Cotoca #2010',             DATEADD(DAY, -220, @hoy), 'suspendida'),
 (15, 'Panadería La Espiga',           '1023456035', 'Alimentos',              'Rosa Pedraza',      'laespiga@panaderia.bo',      '33227788', 'Calle Warnes #33',                       DATEADD(DAY, -330, @hoy), 'inactiva');
SET IDENTITY_INSERT empresas_afiliadas OFF;

-- 5.5 Usuarios (18) ----------------------------------------------------------
-- contrasena_hash: valor de ejemplo con formato bcrypt; NO corresponde a
-- ninguna contraseña real (en el sistema la genera la aplicación).
SET IDENTITY_INSERT usuarios ON;
INSERT INTO usuarios (id, rol_id, empresa_id, creado_por, nombres, apellidos, ci, correo, telefono, contrasena_hash, estado, intentos_fallidos, bloqueado_hasta, ultimo_acceso, modo_visual) VALUES
 ( 1,  1, NULL, NULL, 'Administrador', 'del Sistema',      '1000001', 'admin@recicladora.local',        '70000001', '$2y$12$EjemploDeHashBcryptNoValidoParaIngresarAlSistema0001', 'activo',    0, NULL, DATEADD(HOUR,   -1, @ahora), 'automatico'),
 ( 2,  2, NULL, 1,    'Marcelo',       'Rojas Vaca',       '4567801', 'supervisor@recicladora.local',   '70000002', '$2y$12$EjemploDeHashBcryptNoValidoParaIngresarAlSistema0002', 'activo',    0, NULL, DATEADD(HOUR,   -3, @ahora), 'dia'),
 ( 3,  3, NULL, 1,    'Juan',          'Choque Flores',    '5678902', 'recolector@recicladora.local',   '70000003', '$2y$12$EjemploDeHashBcryptNoValidoParaIngresarAlSistema0003', 'activo',    0, NULL, DATEADD(HOUR,   -2, @ahora), 'dia'),
 ( 4,  3, NULL, 1,    'María',         'Guzmán Paz',       '6789013', 'recolectora2@recicladora.local', '70000004', '$2y$12$EjemploDeHashBcryptNoValidoParaIngresarAlSistema0004', 'activo',    0, NULL, DATEADD(HOUR,   -5, @ahora), 'automatico'),
 ( 5,  3, NULL, 2,    'Luis',          'Mamani Quispe',    '7890124', 'lmamani@recicladora.local',      '70000005', '$2y$12$EjemploDeHashBcryptNoValidoParaIngresarAlSistema0005', 'activo',    0, NULL, DATEADD(DAY,   -40, @ahora), 'noche'),
 ( 6,  4, NULL, 1,    'Pedro',         'Suárez Añez',      '8901235', 'conductor@recicladora.local',    '70000006', '$2y$12$EjemploDeHashBcryptNoValidoParaIngresarAlSistema0006', 'activo',    0, NULL, DATEADD(HOUR,   -4, @ahora), 'dia'),
 ( 7,  6, NULL, 1,    'Rosa',          'Vargas Justiniano','9012346', 'pesaje@recicladora.local',       '70000007', '$2y$12$EjemploDeHashBcryptNoValidoParaIngresarAlSistema0007', 'activo',    0, NULL, DATEADD(HOUR,   -6, @ahora), 'automatico'),
 ( 8,  5, NULL, 2,    'Carlos',        'Pinto Soliz',      '3456712', 'cpinto@recicladora.local',       '70000008', '$2y$12$EjemploDeHashBcryptNoValidoParaIngresarAlSistema0008', 'activo',    0, NULL, NULL, 'automatico'),
 ( 9,  7, NULL, 2,    'Ana',           'Cuéllar Roca',     '3456723', 'acuellar@recicladora.local',     '70000009', '$2y$12$EjemploDeHashBcryptNoValidoParaIngresarAlSistema0009', 'activo',    0, NULL, NULL, 'automatico'),
 (10,  8, NULL, 2,    'Jorge',         'Arteaga Melgar',   '3456734', 'jarteaga@recicladora.local',     '70000010', '$2y$12$EjemploDeHashBcryptNoValidoParaIngresarAlSistema0010', 'activo',    0, NULL, NULL, 'automatico'),
 (11,  9, NULL, 1,    'Lucía',         'Flores Chávez',    '3456745', 'limpieza@recicladora.local',     '70000011', '$2y$12$EjemploDeHashBcryptNoValidoParaIngresarAlSistema0011', 'activo',    0, NULL, DATEADD(DAY,    -1, @ahora), 'dia'),
 (12, 10, NULL, 1,    'Mario',         'Aguilera Rivero',  '3456756', 'maguilera@recicladora.local',    '70000012', '$2y$12$EjemploDeHashBcryptNoValidoParaIngresarAlSistema0012', 'activo',    0, NULL, DATEADD(DAY,    -1, @ahora), 'automatico'),
 (13, 11, NULL, 1,    'Elena',         'Saucedo Ortiz',    '3456767', 'esaucedo@recicladora.local',     '70000013', '$2y$12$EjemploDeHashBcryptNoValidoParaIngresarAlSistema0013', 'bloqueado', 5, DATEADD(MINUTE, 10, @ahora), DATEADD(DAY, -2, @ahora), 'automatico'),
 (14, 12, NULL, 1,    'Patricia',      'Montaño Durán',    '3456778', 'higiene@recicladora.local',      '70000014', '$2y$12$EjemploDeHashBcryptNoValidoParaIngresarAlSistema0014', 'activo',    0, NULL, DATEADD(DAY,    -1, @ahora), 'dia'),
 (15,  3, NULL, 1,    'Raúl',          'Céspedes Toledo',  '3456789', 'rcespedes@recicladora.local',    '70000015', '$2y$12$EjemploDeHashBcryptNoValidoParaIngresarAlSistema0015', 'inactivo',  0, NULL, DATEADD(DAY,  -200, @ahora), 'automatico'),
 (16, 13,    1, 1,    'Gabriela',      'Antelo',           '2345601', 'empresa@andino.local',           '33445566', '$2y$12$EjemploDeHashBcryptNoValidoParaIngresarAlSistema0016', 'activo',    0, NULL, DATEADD(DAY,    -2, @ahora), 'automatico'),
 (17, 13,    2, 1,    'Ramiro',        'Vaca',             '2345612', 'empresa@sanandres.local',        '33441122', '$2y$12$EjemploDeHashBcryptNoValidoParaIngresarAlSistema0017', 'activo',    0, NULL, DATEADD(DAY,    -6, @ahora), 'automatico'),
 (18, 13,    5, 1,    'Hugo',          'Salvatierra',      '2345623', 'empresa@guapay.local',           '33771234', '$2y$12$EjemploDeHashBcryptNoValidoParaIngresarAlSistema0018', 'activo',    0, NULL, DATEADD(DAY,    -1, @ahora), 'automatico');
SET IDENTITY_INSERT usuarios OFF;

-- 5.6 Tipos de material (20) ---------------------------------------------------
SET IDENTITY_INSERT tipos_material ON;
INSERT INTO tipos_material (id, nombre, categoria, codigo_color, es_peligroso, estado, propuesto_por, aprobado_por) VALUES
 ( 1, 'PET (botellas)',                'Plástico', '#1E88E5', 0, 'aprobado',  NULL, 1),
 ( 2, 'PEAD (envases rígidos)',        'Plástico', '#1565C0', 0, 'aprobado',  NULL, 1),
 ( 3, 'PEBD (film y bolsas)',          'Plástico', '#42A5F5', 0, 'aprobado',  NULL, 1),
 ( 4, 'PP (tapas y baldes)',           'Plástico', '#0D47A1', 0, 'aprobado',  NULL, 1),
 ( 5, 'PS (plastoformo)',              'Plástico', '#90CAF9', 0, 'aprobado',  NULL, 1),
 ( 6, 'PVC (tubos)',                   'Plástico', '#5C6BC0', 0, 'aprobado',  NULL, 1),
 ( 7, 'Cartón',                        'Papel',    '#8D6E63', 0, 'aprobado',  NULL, 1),
 ( 8, 'Papel blanco',                  'Papel',    '#BCAAA4', 0, 'aprobado',  NULL, 1),
 ( 9, 'Papel periódico',               'Papel',    '#A1887F', 0, 'aprobado',  NULL, 1),
 (10, 'Papel mixto',                   'Papel',    '#6D4C41', 0, 'aprobado',  NULL, 1),
 (11, 'Vidrio transparente',           'Vidrio',   '#26A69A', 0, 'aprobado',  NULL, 1),
 (12, 'Vidrio ámbar',                  'Vidrio',   '#FF8F00', 0, 'aprobado',  NULL, 1),
 (13, 'Aluminio (latas)',              'Metal',    '#9E9E9E', 0, 'aprobado',  NULL, 1),
 (14, 'Chatarra de hierro',            'Metal',    '#616161', 0, 'aprobado',  NULL, 1),
 (15, 'Cobre',                         'Metal',    '#BF360C', 0, 'aprobado',  NULL, 1),
 (16, 'Tetra Pak',                     'Mixto',    '#43A047', 0, 'aprobado',  NULL, 1),
 (17, 'Baterías plomo-ácido',          'Peligroso','#D32F2F', 1, 'aprobado',  NULL, 1),
 (18, 'Aparatos electrónicos (RAEE)',  'Peligroso','#C62828', 1, 'aprobado',  3,    1),
 (19, 'Aceite vegetal usado',          'Orgánico', '#F9A825', 0, 'pendiente', 7,    NULL),
 (20, 'Llantas',                       'Caucho',   '#212121', 0, 'rechazado', 6,    1);
SET IDENTITY_INSERT tipos_material OFF;

-- 5.7 Precios por kilo (historial) --------------------------------------------
-- Casos: PET, Cartón y Aluminio cambiaron de precio; Cobre solo tiene un
-- precio vencido; RAEE no tiene precio (ambos caen en la consulta 4).
INSERT INTO precios_material (tipo_material_id, precio_kg, vigente_desde, vigente_hasta, registrado_por)
SELECT v.mat, v.precio, DATEADD(DAY, v.desde, @hoy), DATEADD(DAY, v.hasta, @hoy), 1
  FROM (VALUES
        ( 1,  2.20, -365,  -46), ( 1, 2.50,  -45, NULL),
        ( 2,  2.00, -365, NULL), ( 3, 1.20, -365, NULL), ( 4, 1.50, -365, NULL),
        ( 5,  0.60, -365, NULL), ( 6, 0.80, -365, NULL),
        ( 7,  0.60, -365,  -61), ( 7, 0.70,  -60, NULL),
        ( 8,  1.00, -365, NULL), ( 9, 0.50, -365, NULL), (10, 0.40, -365, NULL),
        (11,  0.30, -365, NULL), (12, 0.25, -365, NULL),
        (13,  7.50, -365,  -31), (13, 8.00,  -30, NULL),
        (14,  1.10, -365, NULL),
        (15, 35.00, -365, -200),
        (16,  0.35, -365, NULL), (17, 3.00, -365, NULL)
       ) AS v(mat, precio, desde, hasta);

-- 5.8 Recolecciones (32) -------------------------------------------------------
-- dias = desplazamiento respecto de hoy (negativo = pasado). El folio se
-- arma con el año de la fecha y el número correlativo.
SET IDENTITY_INSERT recolecciones ON;
INSERT INTO recolecciones (id, folio, empresa_id, responsable_id, vehiculo, fecha_programada, hora_inicio, hora_fin, direccion_recojo, estado, observaciones)
SELECT v.n,
       CONCAT('REC-', YEAR(DATEADD(DAY, v.dias, @hoy)), '-', RIGHT(CONCAT('000000', v.n), 6)),
       v.empresa, v.responsable, v.vehiculo,
       DATEADD(DAY, v.dias, @hoy),
       CASE WHEN v.estado = 'completada' THEN CAST(CONCAT(CONVERT(CHAR(10), DATEADD(DAY, v.dias, @hoy), 23), ' ', v.hi, ':00') AS DATETIME2(0)) END,
       CASE WHEN v.estado = 'completada' THEN CAST(CONCAT(CONVERT(CHAR(10), DATEADD(DAY, v.dias, @hoy), 23), ' ', v.hf, ':00') AS DATETIME2(0)) END,
       e.direccion, v.estado, v.obs
  FROM (VALUES
        ( 1,  1, 3, '2345-KLM', -110, '08:00', '09:40', 'completada', NULL),
        ( 2,  2, 4, '3456-BCD', -105, '09:00', '10:15', 'completada', NULL),
        ( 3,  3, 5, '2345-KLM', -100, '08:30', '10:00', 'completada', 'Material hospitalario no infeccioso separado en origen'),
        ( 4,  5, 6, '4567-FGH',  -96, '07:30', '09:45', 'completada', NULL),
        ( 5,  1, 7, '3456-BCD',  -90, '10:00', '11:00', 'completada', NULL),
        ( 6, 15, 3, '2345-KLM',  -84, '08:00', '09:20', 'completada', 'Última recolección antes del cierre de la panadería'),
        ( 7,  6, 5, '4567-FGH',  -80, '09:00', '10:30', 'completada', NULL),
        ( 8,  5, 4, '3456-BCD',  -75, '08:00', '10:10', 'completada', NULL),
        ( 9, 14, 5, '2345-KLM',  -70, '14:00', '15:30', 'completada', 'Baterías entregadas en contenedor hermético'),
        (10,  9, 6, '4567-FGH',  -66, '08:00', '09:00', 'completada', NULL),
        (11,  1, 3, '2345-KLM',  -61, '08:00', '09:35', 'completada', NULL),
        (12, 10, 5, '3456-BCD',  -58, NULL,    NULL,    'cancelada',  'La obra estaba cerrada por feriado'),
        (13,  5, 6, '4567-FGH',  -52, '07:30', '10:00', 'completada', NULL),
        (14,  2, 4, '3456-BCD',  -45, '09:00', '10:00', 'completada', NULL),
        (15,  3, 7, '2345-KLM',  -40, '08:30', '09:30', 'completada', 'Se encontró material contaminado con restos de alimentos'),
        (16,  8, 3, '2345-KLM',  -35, '15:00', '16:00', 'completada', NULL),
        (17, 11, 4, '3456-BCD',  -28, '08:00', '09:00', 'completada', NULL),
        (18,  1, 6, '4567-FGH',  -24, '08:00', '09:50', 'completada', NULL),
        (19,  5, 3, '2345-KLM',  -20, '07:30', '10:15', 'completada', NULL),
        (20, 12, 7, '4567-FGH',  -16, '09:00', '10:30', 'completada', NULL),
        (21,  6, 4, '5678-JKL',  -12, '08:00', '09:10', 'completada', 'Se usó la camioneta de apoyo'),
        (22,  1, 2, '2345-KLM',   -9, '08:30', '09:45', 'completada', 'Recolección supervisada por cambio de ruta'),
        (23,  9, 6, '4567-FGH',   -6, NULL,    NULL,    'cancelada',  'Camión en mantenimiento'),
        (24,  2, 3, '2345-KLM',   -3, '08:00', '09:15', 'completada', NULL),
        (25,  5, 4, '3456-BCD',    0, '07:00', '08:40', 'completada', NULL),
        (26,  3, 7, '4567-FGH',    0, '07:30', '08:30', 'completada', NULL),
        (27,  1, 3, '2345-KLM',    0, NULL,    NULL,    'en_ruta',    NULL),
        (28,  7, 6, '4567-FGH',    0, NULL,    NULL,    'en_ruta',    NULL),
        (29, 11, 4, '3456-BCD',    0, NULL,    NULL,    'en_ruta',    NULL),
        (30,  4, 3, '2345-KLM',    0, NULL,    NULL,    'programada', 'Segunda ruta del día'),
        (31,  8, 6, '4567-FGH',    2, NULL,    NULL,    'programada', NULL),
        (32, 10, 7, '3456-BCD',    3, NULL,    NULL,    'programada', 'Llevar guantes anticorte: hay vidrio de obra')
       ) AS v(n, empresa, responsable, vehiculo, dias, hi, hf, estado, obs)
  JOIN empresas_afiliadas e ON e.id = v.empresa
 ORDER BY v.n;
SET IDENTITY_INSERT recolecciones OFF;

-- Las 3 recolecciones en curso empezaron hace un rato (respecto de la hora
-- en que se ejecuta el script).
UPDATE recolecciones SET hora_inicio = DATEADD(MINUTE, -95, @ahora) WHERE id = 27;
UPDATE recolecciones SET hora_inicio = DATEADD(MINUTE, -50, @ahora) WHERE id = 28;
UPDATE recolecciones SET hora_inicio = DATEADD(MINUTE, -20, @ahora) WHERE id = 29;

-- 5.9 Detalle de materiales (62 filas) ------------------------------------------
-- El precio aplicado es el que estaba VIGENTE en la fecha de cada recolección
-- (se busca en el historial de precios). El trigger 3.1 calcula los totales.
INSERT INTO recoleccion_detalles (recoleccion_id, tipo_material_id, peso_kg, cantidad_unidades, estado_material, precio_kg_aplicado)
SELECT v.rec, v.mat, v.kg, v.unidades, v.estado, p.precio_kg
  FROM (VALUES
        ( 1,  1,  85.5, CAST(NULL AS INT), 'limpio'), ( 1,  7, 120.0, NULL, 'limpio'), ( 1, 13,  15.2, NULL, 'limpio'),
        ( 2,  8,  60.0, NULL, 'limpio'),      ( 2,  9,  45.0, NULL, 'mixto'),  ( 2,  1,  20.5, NULL, 'limpio'),
        ( 3,  1,  30.0, NULL, 'contaminado'), ( 3,  4,  18.0, NULL, 'mixto'),  ( 3, 17,  12.0,    3, 'limpio'),
        ( 4,  1, 210.0, NULL, 'limpio'),      ( 4, 11, 150.0, NULL, 'limpio'), ( 4, 12,  95.0, NULL, 'limpio'), ( 4, 13, 40.0, NULL, 'limpio'),
        ( 5,  7, 140.0, NULL, 'limpio'),      ( 5,  3,  35.0, NULL, 'mixto'),
        ( 6,  7,  60.0, NULL, 'limpio'),      ( 6, 10,  25.0, NULL, 'mixto'),
        ( 7,  7,  80.0, NULL, 'limpio'),      ( 7,  1,  40.0, NULL, 'limpio'),
        ( 8,  1, 190.0, NULL, 'limpio'),      ( 8, 11, 130.0, NULL, 'limpio'), ( 8,  2,  55.0, NULL, 'limpio'),
        ( 9, 14, 320.0, NULL, 'mixto'),       ( 9, 17,  45.0,    2, 'limpio'),
        (10,  8,  95.0, NULL, 'limpio'),      (10, 10,  70.0, NULL, 'limpio'),
        (11,  7, 160.0, NULL, 'limpio'),      (11,  1,  50.0, NULL, 'limpio'), (11, 16,  22.0, NULL, 'mixto'),
        (13,  1, 230.0, NULL, 'limpio'),      (13, 13,  55.0, NULL, 'limpio'), (13, 11, 120.0, NULL, 'mixto'),
        (14,  8,  70.0, NULL, 'limpio'),      (14,  9,  30.0, NULL, 'limpio'),
        (15,  1,  25.0, NULL, 'contaminado'), (15,  5,  10.0, NULL, 'contaminado'),
        (16, 12,  45.0, NULL, 'limpio'),      (16,  7,  35.0, NULL, 'mixto'),  (16,  3,  15.0, NULL, 'contaminado'),
        (17,  1,  18.0, NULL, 'mixto'),       (17,  7,  22.0, NULL, 'limpio'),
        (18,  7, 175.0, NULL, 'limpio'),      (18,  1,  65.0, NULL, 'limpio'), (18, 13,  20.0, NULL, 'limpio'),
        (19,  1, 250.0, NULL, 'limpio'),      (19, 11, 140.0, NULL, 'limpio'), (19,  2,  60.0, NULL, 'limpio'), (19, 13, 48.0, NULL, 'limpio'),
        (20, 14, 110.0, NULL, 'mixto'),       (20,  7,  40.0, NULL, 'limpio'),
        (21,  7,  90.0, NULL, 'limpio'),      (21,  1,  35.0, NULL, 'mixto'),
        (22,  7, 150.0, NULL, 'limpio'),      (22,  4,  25.0, NULL, 'limpio'),
        (24,  8,  65.0, NULL, 'limpio'),      (24, 10,  40.0, NULL, 'mixto'),
        (25,  1, 205.0, NULL, 'limpio'),      (25, 11, 110.0, NULL, 'limpio'),
        (26,  1,  22.0, NULL, 'contaminado'), (26,  4,  14.0, NULL, 'mixto'),  (26,  6,   8.0, NULL, 'contaminado'),
        (27,  7,  60.0, NULL, 'limpio')
       ) AS v(rec, mat, kg, unidades, estado)
  JOIN recolecciones r    ON r.id = v.rec
  JOIN precios_material p ON p.tipo_material_id = v.mat
                         AND r.fecha_programada BETWEEN p.vigente_desde AND COALESCE(p.vigente_hasta, '9999-12-31');

-- 5.10 Pagos (20) --------------------------------------------------------------
INSERT INTO pagos (empresa_id, recoleccion_id, concepto, monto, metodo, referencia_transaccion, estado, respuesta_pasarela, fecha_pago, created_at)
SELECT v.empresa, v.recoleccion, v.concepto, v.monto, v.metodo,
       CONCAT('SIM-', FORMAT(DATEADD(DAY, v.dias, @hoy), 'yyyyMMdd'), '-', RIGHT(CONCAT('0000', v.n), 4)),
       v.estado,
       JSON_OBJECT('codigo': CASE v.estado WHEN 'rechazado' THEN 'FONDOS_INSUFICIENTES' WHEN 'pendiente' THEN NULL ELSE 'APROBADO' END,
                   'pasarela': 'simulada' NULL ON NULL),
       CASE WHEN v.estado IN ('aprobado', 'reembolsado')
            THEN CAST(CONCAT(CONVERT(CHAR(10), DATEADD(DAY, v.dias, @hoy), 23), ' 10:15:00') AS DATETIME2(0)) END,
       CAST(CONCAT(CONVERT(CHAR(10), DATEADD(DAY, v.dias, @hoy), 23), ' 10:00:00') AS DATETIME2(0))
  FROM (VALUES
        ( 1,  1, CAST(NULL AS BIGINT), 'afiliacion',   500.00, 'transferencia', 'aprobado',    -120),
        ( 2,  2, NULL,         'afiliacion',           500.00, 'qr',            'aprobado',    -118),
        ( 3,  3, NULL,         'afiliacion',           500.00, 'tarjeta',       'aprobado',    -115),
        ( 4,  5, NULL,         'afiliacion',           500.00, 'transferencia', 'aprobado',    -110),
        ( 5,  4, NULL,         'afiliacion',           500.00, 'tarjeta',       'rechazado',    -85),
        ( 6,  6, NULL,         'afiliacion',           500.00, 'transferencia', 'aprobado',     -90),
        ( 7,  9, NULL,         'afiliacion',           500.00, 'qr',            'aprobado',     -70),
        ( 8,  1, NULL,         'mensualidad',          150.00, 'qr',            'aprobado',     -60),
        ( 9, 14, NULL,         'mensualidad',          150.00, 'transferencia', 'pendiente',    -40),
        (10,  3, 15,           'servicio_recoleccion',  80.00, 'tarjeta',       'reembolsado',  -39),
        (11,  8, 16,           'servicio_recoleccion',  60.00, 'qr',            'aprobado',     -34),
        (12,  1, NULL,         'mensualidad',          150.00, 'qr',            'aprobado',     -30),
        (13,  5, NULL,         'mensualidad',          200.00, 'tarjeta',       'aprobado',     -30),
        (14, 11, NULL,         'afiliacion',           500.00, 'tarjeta',       'pendiente',    -28),
        (15, 12, NULL,         'afiliacion',           500.00, 'qr',            'aprobado',     -20),
        (16,  5, 19,           'servicio_recoleccion', 120.00, 'transferencia', 'aprobado',     -19),
        (17,  2, NULL,         'mensualidad',          100.00, 'qr',            'rechazado',    -15),
        (18,  2, NULL,         'mensualidad',          100.00, 'qr',            'aprobado',     -14),
        (19,  1, NULL,         'mensualidad',          150.00, 'qr',            'pendiente',      0),
        (20,  5, 25,           'servicio_recoleccion', 120.00, 'qr',            'pendiente',      0)
       ) AS v(n, empresa, recoleccion, concepto, monto, metodo, estado, dias)
 ORDER BY v.n;

-- 5.11 Limpiezas (13) ----------------------------------------------------------
INSERT INTO limpiezas (usuario_id, area, tipo_tarea, fecha, hora_inicio, hora_fin, productos_utilizados, epp_verificado, observaciones)
SELECT v.usuario, v.area, v.tarea, DATEADD(DAY, v.dias, @hoy), CAST(v.hi AS TIME(0)), CAST(v.hf AS TIME(0)), v.productos, v.epp, v.obs
  FROM (VALUES
        (11, 'planta',             'barrido',         -6, '07:00', '07:45', NULL,                           1, NULL),
        (11, 'planta',             'desinfeccion',    -5, '16:00', '17:00', 'Hipoclorito de sodio al 1 %',  1, NULL),
        (11, 'zona_clasificacion', 'retiro_residuos', -3, '15:00', '15:40', NULL,                           1, 'Se retiraron restos no reciclables'),
        (11, 'patio',              'barrido',         -1, '07:00', '08:00', NULL,                           1, NULL),
        (11, 'planta',             'lavado',           0, '07:00', NULL,    'Detergente industrial',        1, 'En curso'),
        (12, 'vehiculos',          'lavado',          -4, '17:00', '18:10', 'Detergente y desengrasante',   1, 'Camión 2345-KLM'),
        (12, 'vehiculos',          'desengrase',      -2, '17:00', '18:00', 'Desengrasante biodegradable',  0, 'Trabajó sin guantes de nitrilo'),
        (12, 'vehiculos',          'desinfeccion',     0, '06:30', NULL,    'Amonio cuaternario',           1, 'Camión 4567-FGH'),
        (13, 'centro_acopio',      'barrido',         -7, '07:00', '08:00', NULL,                           1, NULL),
        (13, 'centro_acopio',      'retiro_residuos', -6, '14:00', '15:30', NULL,                           0, NULL),
        (13, 'centro_acopio',      'lavado',          -1, '15:00', NULL,    'Detergente',                   1, 'Quedó pendiente por lluvia'),
        (14, 'banos',              'desinfeccion',    -1, '09:00', '09:30', 'Hipoclorito de sodio',         1, 'Inspección semanal de higiene'),
        (14, 'oficinas',           'barrido',         -1, '18:00', '18:30', NULL,                           1, NULL)
       ) AS v(usuario, area, tarea, dias, hi, hf, productos, epp, obs);

-- 5.12 Auditoría (muestra de eventos) -------------------------------------------
INSERT INTO auditoria (tipo_evento, usuario_id, correo_intentado, modulo, tabla_afectada, registro_id, metodo_http, ruta, codigo_respuesta, ip, datos_previos, datos_nuevos, created_at) VALUES
 ('login_exitoso',   1,    'admin@recicladora.local',   'auth',          NULL,               NULL, 'POST', '/api/v1/auth/login',           200, '192.168.1.10', NULL, NULL, DATEADD(HOUR, -1, @ahora)),
 ('login_fallido',   NULL, 'desconocido@correo.com',    'auth',          NULL,               NULL, 'POST', '/api/v1/auth/login',           401, '181.115.20.4', NULL, NULL, DATEADD(DAY, -2, @ahora)),
 ('login_fallido',   13,   'esaucedo@recicladora.local','auth',          NULL,               NULL, 'POST', '/api/v1/auth/login',           401, '192.168.1.23', NULL, NULL, DATEADD(MINUTE, -20, @ahora)),
 ('bloqueo',         13,   'esaucedo@recicladora.local','auth',          'usuarios',         13,   'POST', '/api/v1/auth/login',           423, '192.168.1.23', '{"estado": "activo"}', '{"estado": "bloqueado"}', DATEADD(MINUTE, -19, @ahora)),
 ('crear',           2,    NULL,                        'recolecciones', 'recolecciones',    30,   'POST', '/api/v1/recolecciones',        201, '192.168.1.11', NULL, '{"folio": "REC-30", "estado": "programada"}', DATEADD(HOUR, -3, @ahora)),
 ('actualizar',      1,    NULL,                        'materiales',    'precios_material', 13,   'POST', '/api/v1/materiales/13/precios',201, '192.168.1.10', '{"precio_kg": 7.50}', '{"precio_kg": 8.00}', CAST(CONCAT(CONVERT(CHAR(10), DATEADD(DAY, -30, @hoy), 23), ' 09:00:00') AS DATETIME2(0))),
 ('acceso_denegado', 3,    NULL,                        'pagos',         NULL,               NULL, 'GET',  '/api/v1/pagos',                403, '192.168.1.30', NULL, NULL, DATEADD(HOUR, -2, @ahora)),
 ('pago',            16,   NULL,                        'pagos',         'pagos',            12,   'POST', '/api/v1/pagos/12/pagar',       200, '200.87.15.9',  '{"estado": "pendiente"}', '{"estado": "aprobado"}', CAST(CONCAT(CONVERT(CHAR(10), DATEADD(DAY, -30, @hoy), 23), ' 10:15:00') AS DATETIME2(0))),
 ('logout',          1,    NULL,                        'auth',          NULL,               NULL, 'POST', '/api/v1/auth/logout',          200, '192.168.1.10', NULL, NULL, DATEADD(MINUTE, -30, @ahora));

-- 5.13 Sesiones (tokens; se guarda solo su hash SHA-256 en hexadecimal) -----------
INSERT INTO sesiones (usuario_id, nombre, token_hash, ultimo_uso, expira_en, created_at) VALUES
 ( 1, 'spa', LOWER(CONVERT(CHAR(64), HASHBYTES('SHA2_256', 'token-demo-admin'), 2)),  DATEADD(MINUTE, -5, @ahora), DATEADD(HOUR, 7, @ahora), DATEADD(HOUR, -1, @ahora)),
 ( 3, 'spa', LOWER(CONVERT(CHAR(64), HASHBYTES('SHA2_256', 'token-demo-juan'), 2)),   DATEADD(HOUR,  -1, @ahora),  DATEADD(HOUR, 6, @ahora), DATEADD(HOUR, -2, @ahora)),
 (16, 'spa', LOWER(CONVERT(CHAR(64), HASHBYTES('SHA2_256', 'token-demo-andino'), 2)), DATEADD(DAY,   -2, @ahora),  DATEADD(HOUR, 8, DATEADD(DAY, -2, @ahora)), DATEADD(DAY, -2, @ahora));

-- 5.14 Con IDENTITY_INSERT, SQL Server ajusta solo el contador de cada tabla:
--      el próximo id continúa después del mayor cargado a mano (no hace falta
--      el setval de PostgreSQL).
GO


-- =============================================================================
-- 6. REPORTES MENSUALES
--    Se generan con el procedimiento 3.5 para los 3 meses anteriores al actual.
-- =============================================================================
DECLARE @reportes TABLE (periodo CHAR(7), reportes_creados INT);
DECLARE @mes_actual DATE = DATEFROMPARTS(YEAR(GETDATE()), MONTH(GETDATE()), 1);
DECLARE @m DATE = DATEADD(MONTH, -3, @mes_actual);
DECLARE @anio INT, @mes INT, @creados INT;

WHILE @m < @mes_actual
BEGIN
    SET @anio = YEAR(@m);
    SET @mes  = MONTH(@m);
    EXEC sp_generar_reportes_mes @anio, @mes, 1, @creados OUTPUT;
    INSERT INTO @reportes VALUES (FORMAT(@m, 'yyyy-MM'), @creados);
    SET @m = DATEADD(MONTH, 1, @m);
END;

SELECT periodo, reportes_creados FROM @reportes ORDER BY periodo;
GO


-- =============================================================================
-- 7. PRUEBAS DE INTEGRIDAD
--    Cada bloque intenta algo PROHIBIDO. Si la base lo rechaza, muestra
--    "OK". Si lo aceptara, el script se detiene con un error.
--    Números de error de SQL Server: 547 = CHECK o FK, 2627 = UNIQUE,
--    2601 = índice único; 50001-50003 = errores de los triggers y
--    procedimientos de la sección 3.
-- =============================================================================
DECLARE @rechazado BIT;

-- 7.1 CHECK: el peso debe ser mayor que cero.
SET @rechazado = 0;
BEGIN TRY
    INSERT INTO recoleccion_detalles (recoleccion_id, tipo_material_id, peso_kg, estado_material, precio_kg_aplicado)
    VALUES (30, 1, -5, 'limpio', 2.50);
END TRY
BEGIN CATCH
    IF ERROR_NUMBER() = 547 AND ERROR_MESSAGE() LIKE '%CHECK%' SET @rechazado = 1; ELSE THROW;
END CATCH;
IF @rechazado = 0 THROW 50090, 'FALLA: se aceptó un peso negativo', 1;
PRINT 'OK 7.1  CHECK rechazó un peso negativo';

-- 7.2 FK NO ACTION: no se borra una empresa con historial.
SET @rechazado = 0;
BEGIN TRY
    DELETE FROM empresas_afiliadas WHERE id = 1;
END TRY
BEGIN CATCH
    IF ERROR_NUMBER() = 547 AND ERROR_MESSAGE() LIKE '%REFERENCE%' SET @rechazado = 1; ELSE THROW;
END CATCH;
IF @rechazado = 0 THROW 50090, 'FALLA: se borró una empresa con recolecciones', 1;
PRINT 'OK 7.2  La FK impidió borrar una empresa con historial';

-- 7.3 UNIQUE: no se repite el NIT.
SET @rechazado = 0;
BEGIN TRY
    INSERT INTO empresas_afiliadas (razon_social, nit) VALUES ('Copia S.A.', '1023456021');
END TRY
BEGIN CATCH
    IF ERROR_NUMBER() = 2627 SET @rechazado = 1; ELSE THROW;
END CATCH;
IF @rechazado = 0 THROW 50090, 'FALLA: se aceptó un NIT repetido', 1;
PRINT 'OK 7.3  UNIQUE rechazó un NIT repetido';

-- 7.4 Trigger: no se completa una recolección sin materiales.
SET @rechazado = 0;
BEGIN TRY
    UPDATE recolecciones
       SET estado = 'completada', hora_inicio = DATEADD(HOUR, -1, GETDATE()), hora_fin = GETDATE()
     WHERE id = 30;
END TRY
BEGIN CATCH
    IF ERROR_NUMBER() = 50001 SET @rechazado = 1; ELSE THROW;
    PRINT CONCAT('OK 7.4  Trigger: ', ERROR_MESSAGE());
END CATCH;
IF @rechazado = 0 THROW 50090, 'FALLA: se completó una recolección vacía', 1;

-- 7.5 Trigger: la auditoría no se puede modificar ni borrar.
SET @rechazado = 0;
BEGIN TRY
    DELETE FROM auditoria WHERE id = 1;
END TRY
BEGIN CATCH
    IF ERROR_NUMBER() = 50002 SET @rechazado = 1; ELSE THROW;
    PRINT CONCAT('OK 7.5  Trigger: ', ERROR_MESSAGE());
END CATCH;
IF @rechazado = 0 THROW 50090, 'FALLA: se borró un registro de auditoría', 1;

-- 7.6 Índice único filtrado: un material no puede tener dos precios vigentes.
SET @rechazado = 0;
BEGIN TRY
    INSERT INTO precios_material (tipo_material_id, precio_kg) VALUES (1, 9.99);
END TRY
BEGIN CATCH
    IF ERROR_NUMBER() = 2601 SET @rechazado = 1; ELSE THROW;
END CATCH;
IF @rechazado = 0 THROW 50090, 'FALLA: se aceptaron dos precios vigentes', 1;
PRINT 'OK 7.6  El índice filtrado rechazó un segundo precio vigente';

-- 7.7 Reportes inmutables: no se regenera un mes cerrado.
SET @rechazado = 0;
DECLARE @mes_pasado DATE = DATEADD(MONTH, -1, GETDATE());
DECLARE @a INT = YEAR(@mes_pasado), @me INT = MONTH(@mes_pasado);
BEGIN TRY
    EXEC sp_generar_reportes_mes @a, @me;
END TRY
BEGIN CATCH
    IF ERROR_NUMBER() = 50003 SET @rechazado = 1; ELSE THROW;
    PRINT CONCAT('OK 7.7  ', ERROR_MESSAGE());
END CATCH;
IF @rechazado = 0 THROW 50090, 'FALLA: se duplicó un reporte mensual', 1;

-- 7.8 Columna calculada y trigger: los totales cuadran con el detalle.
IF EXISTS (SELECT 1
             FROM recolecciones r
             LEFT JOIN recoleccion_detalles d ON d.recoleccion_id = r.id
            GROUP BY r.id, r.total_kg, r.total_valor
           HAVING r.total_kg <> COALESCE(SUM(d.peso_kg), 0)
               OR r.total_valor <> ROUND(COALESCE(SUM(d.valor_total), 0), 2))
    THROW 50090, 'FALLA: hay totales que no cuadran con su detalle', 1;
PRINT 'OK 7.8  Los totales de las 32 recolecciones cuadran con su detalle';
GO


-- =============================================================================
-- 8. LAS 15 CONSULTAS REQUERIDAS
-- =============================================================================

-- -----------------------------------------------------------------------------
-- Consulta 1. Personal de la recicladora con su rol, ordenado por apellido.
-- (equivale a "médicos con su especialidad principal")
-- Se excluyen las cuentas de empresa (empresa_id no nulo).
-- -----------------------------------------------------------------------------
SELECT u.apellidos,
       u.nombres,
       u.ci,
       r.nombre AS rol,
       u.estado,
       u.telefono
  FROM usuarios u
  JOIN roles r ON r.id = u.rol_id
 WHERE u.empresa_id IS NULL
 ORDER BY u.apellidos, u.nombres;

-- -----------------------------------------------------------------------------
-- Consulta 2. Recolecciones en curso ahora mismo (estado en_ruta).
-- (equivale a "pacientes hospitalizados actualmente, sin fecha de alta")
-- -----------------------------------------------------------------------------
SELECT r.folio,
       e.razon_social                              AS empresa,
       CONCAT(u.nombres, ' ', u.apellidos)         AS responsable,
       r.vehiculo,
       FORMAT(r.hora_inicio, 'HH:mm')              AS salio_a_las,
       DATEDIFF(MINUTE, r.hora_inicio, GETDATE())  AS minutos_en_ruta,
       r.total_kg                                  AS kg_registrados_hasta_ahora
  FROM recolecciones r
  JOIN empresas_afiliadas e ON e.id = r.empresa_id
  JOIN usuarios u           ON u.id = r.responsable_id
 WHERE r.estado = 'en_ruta'
 ORDER BY r.hora_inicio;

-- -----------------------------------------------------------------------------
-- Consulta 3. Recolecciones por responsable en el último mes, por estado.
-- (equivale a "consultas por médico en el último mes")
-- -----------------------------------------------------------------------------
SELECT CONCAT(u.nombres, ' ', u.apellidos)                        AS responsable,
       ro.nombre                                                  AS rol,
       COUNT(*)                                                   AS total,
       SUM(CASE WHEN r.estado = 'completada' THEN 1 ELSE 0 END)   AS completadas,
       SUM(CASE WHEN r.estado = 'en_ruta'    THEN 1 ELSE 0 END)   AS en_ruta,
       SUM(CASE WHEN r.estado = 'programada' THEN 1 ELSE 0 END)   AS programadas,
       SUM(CASE WHEN r.estado = 'cancelada'  THEN 1 ELSE 0 END)   AS canceladas,
       SUM(r.total_kg)                                            AS kg_recolectados
  FROM recolecciones r
  JOIN usuarios u ON u.id = r.responsable_id
  JOIN roles ro   ON ro.id = u.rol_id
 WHERE r.fecha_programada >= DATEADD(MONTH, -1, CAST(GETDATE() AS DATE))
   AND r.fecha_programada <= CAST(GETDATE() AS DATE)
 GROUP BY u.id, u.nombres, u.apellidos, ro.nombre
 ORDER BY total DESC, responsable;

-- -----------------------------------------------------------------------------
-- Consulta 4. Materiales aprobados SIN precio vigente (no se pueden valorizar
-- en una recolección). (equivale a "medicamentos bajo el stock mínimo":
-- es la alerta de inventario/catálogo de este negocio)
-- -----------------------------------------------------------------------------
SELECT m.id,
       m.nombre,
       m.categoria,
       m.es_peligroso,
       MAX(p.vigente_hasta) AS ultimo_precio_vencio_el,
       CASE WHEN COUNT(p.id) = 0 THEN 'Nunca tuvo precio' ELSE 'Precio vencido' END AS situacion
  FROM tipos_material m
  LEFT JOIN precios_material p ON p.tipo_material_id = m.id
 WHERE m.estado = 'aprobado'
   AND NOT EXISTS (SELECT 1 FROM v_precio_vigente v WHERE v.tipo_material_id = m.id)
 GROUP BY m.id, m.nombre, m.categoria, m.es_peligroso
 ORDER BY m.nombre;

-- -----------------------------------------------------------------------------
-- Consulta 5. Historial de recolecciones de una empresa, buscada por su NIT.
-- (equivale a "historial de consultas de un paciente por CI")
-- Cambie el NIT para consultar otra empresa.
-- -----------------------------------------------------------------------------
SELECT h.folio,
       h.fecha_programada,
       h.estado,
       h.responsable,
       h.total_kg,
       h.total_valor,
       h.materiales
  FROM v_historial_empresa h
 WHERE h.nit = '1023456021'          -- Distribuidora Andino S.A.
 ORDER BY h.fecha_programada DESC;

-- -----------------------------------------------------------------------------
-- Consulta 6. Duración promedio de las recolecciones completadas por vehículo.
-- (equivale a "promedio de días de hospitalización por sala")
-- -----------------------------------------------------------------------------
SELECT r.vehiculo,
       COUNT(*)                                                                  AS recolecciones_completadas,
       CAST(AVG(CAST(DATEDIFF(MINUTE, r.hora_inicio, r.hora_fin) AS DECIMAL(10,2))) AS DECIMAL(10,1)) AS minutos_promedio,
       MIN(DATEDIFF(MINUTE, r.hora_inicio, r.hora_fin))                          AS minutos_minimo,
       MAX(DATEDIFF(MINUTE, r.hora_inicio, r.hora_fin))                          AS minutos_maximo,
       CAST(AVG(r.total_kg) AS DECIMAL(12,1))                                    AS kg_promedio_por_viaje
  FROM recolecciones r
 WHERE r.estado = 'completada'
 GROUP BY r.vehiculo
 ORDER BY minutos_promedio DESC;

-- -----------------------------------------------------------------------------
-- Consulta 7. Los 5 materiales más reciclados (por kilos).
-- (equivale a "los 5 medicamentos más recetados")
-- -----------------------------------------------------------------------------
SELECT TOP 5
       m.nombre,
       m.categoria,
       SUM(d.peso_kg)                                 AS kg_totales,
       COUNT(DISTINCT d.recoleccion_id)               AS veces_recolectado,
       CAST(SUM(d.valor_total) AS DECIMAL(16,2))      AS valor_bs
  FROM recoleccion_detalles d
  JOIN recolecciones r  ON r.id = d.recoleccion_id
  JOIN tipos_material m ON m.id = d.tipo_material_id
 WHERE r.estado = 'completada'
 GROUP BY m.id, m.nombre, m.categoria
 ORDER BY kg_totales DESC;

-- -----------------------------------------------------------------------------
-- Consulta 8. Personal activo que puede ejecutar recolecciones pero no tuvo
-- ninguna en los últimos 30 días. (equivale a "médicos sin consultas en los
-- últimos 30 días")
-- -----------------------------------------------------------------------------
SELECT CONCAT(u.nombres, ' ', u.apellidos) AS trabajador,
       r.nombre                            AS rol,
       (SELECT MAX(x.fecha_programada)
          FROM recolecciones x
         WHERE x.responsable_id = u.id)    AS ultima_recoleccion
  FROM usuarios u
  JOIN roles r        ON r.id = u.rol_id
  JOIN rol_permiso rp ON rp.rol_id = r.id
  JOIN permisos p     ON p.id = rp.permiso_id AND p.codigo = 'recoleccion.ejecutar'
 WHERE u.estado = 'activo'
   AND r.nombre <> 'Administrador del sistema'
   AND NOT EXISTS (SELECT 1
                     FROM recolecciones x
                    WHERE x.responsable_id = u.id
                      AND x.fecha_programada BETWEEN DATEADD(DAY, -30, CAST(GETDATE() AS DATE)) AND CAST(GETDATE() AS DATE))
 ORDER BY trabajador;

-- -----------------------------------------------------------------------------
-- Consulta 9. Total facturado (pagos aprobados) y deuda pendiente por empresa.
-- (equivale a "total facturado por consultas por médico")
-- -----------------------------------------------------------------------------
SELECT e.razon_social,
       e.estado                                                           AS estado_empresa,
       SUM(CASE WHEN p.estado = 'aprobado'    THEN 1       ELSE 0 END)    AS pagos_aprobados,
       SUM(CASE WHEN p.estado = 'aprobado'    THEN p.monto ELSE 0 END)    AS total_facturado_bs,
       SUM(CASE WHEN p.estado = 'pendiente'   THEN p.monto ELSE 0 END)    AS pendiente_bs,
       SUM(CASE WHEN p.estado = 'reembolsado' THEN p.monto ELSE 0 END)    AS reembolsado_bs
  FROM empresas_afiliadas e
  JOIN pagos p ON p.empresa_id = e.id
 GROUP BY e.id, e.razon_social, e.estado
 ORDER BY total_facturado_bs DESC, e.razon_social;

-- -----------------------------------------------------------------------------
-- Consulta 10. Empresas con más de 3 recolecciones completadas en su historial.
-- (equivale a "pacientes con más de 3 hospitalizaciones históricas")
-- -----------------------------------------------------------------------------
SELECT e.razon_social,
       e.sector,
       COUNT(*)                   AS recolecciones_completadas,
       SUM(r.total_kg)            AS kg_totales,
       MIN(r.fecha_programada)    AS primera,
       MAX(r.fecha_programada)    AS ultima
  FROM recolecciones r
  JOIN empresas_afiliadas e ON e.id = r.empresa_id
 WHERE r.estado = 'completada'
 GROUP BY e.id, e.razon_social, e.sector
HAVING COUNT(*) > 3
 ORDER BY recolecciones_completadas DESC;

-- -----------------------------------------------------------------------------
-- Consulta 11. Ocupación de los vehículos HOY: recolecciones asignadas a
-- cada uno por estado y si el vehículo está libre ahora.
-- (equivale a "ocupación actual de cada sala: camas usadas vs disponibles")
-- -----------------------------------------------------------------------------
SELECT v.vehiculo,
       SUM(CASE WHEN r.estado = 'completada' THEN 1 ELSE 0 END) AS completadas_hoy,
       SUM(CASE WHEN r.estado = 'en_ruta'    THEN 1 ELSE 0 END) AS en_ruta_ahora,
       SUM(CASE WHEN r.estado = 'programada' THEN 1 ELSE 0 END) AS programadas_hoy,
       CASE WHEN SUM(CASE WHEN r.estado = 'en_ruta' THEN 1 ELSE 0 END) > 0
            THEN 'OCUPADO' ELSE 'LIBRE' END                     AS situacion_actual
  FROM (SELECT DISTINCT vehiculo FROM recolecciones WHERE vehiculo IS NOT NULL) v
  LEFT JOIN recolecciones r ON r.vehiculo = v.vehiculo AND r.fecha_programada = CAST(GETDATE() AS DATE)
 GROUP BY v.vehiculo
 ORDER BY v.vehiculo;

-- -----------------------------------------------------------------------------
-- Consulta 12. Recolecciones completadas HOY con el detalle de materiales.
-- (equivale a "recetas emitidas hoy con detalle de medicamentos")
-- -----------------------------------------------------------------------------
SELECT r.folio,
       e.razon_social                         AS empresa,
       m.nombre                               AS material,
       d.peso_kg,
       d.estado_material,
       d.precio_kg_aplicado,
       CAST(d.valor_total AS DECIMAL(16,2))   AS valor_bs
  FROM recolecciones r
  JOIN empresas_afiliadas e   ON e.id = r.empresa_id
  JOIN recoleccion_detalles d ON d.recoleccion_id = r.id
  JOIN tipos_material m       ON m.id = d.tipo_material_id
 WHERE r.estado = 'completada'
   AND r.fecha_programada = CAST(GETDATE() AS DATE)
 ORDER BY r.folio, d.peso_kg DESC;

-- -----------------------------------------------------------------------------
-- Consulta 13. Empresas que entregaron material contaminado o peligroso en
-- los últimos 90 días: necesitan capacitación en separación en origen.
-- (equivale a "pacientes con el mismo grupo sanguíneo que necesitan
-- donaciones": identifica a quién hay que contactar por una necesidad)
-- -----------------------------------------------------------------------------
SELECT e.razon_social,
       e.contacto_nombre,
       e.telefono,
       SUM(CASE WHEN d.estado_material = 'contaminado' THEN d.peso_kg ELSE 0 END)   AS kg_contaminados,
       SUM(CASE WHEN m.es_peligroso = 1 THEN d.peso_kg ELSE 0 END)                  AS kg_peligrosos,
       CAST(100.0 * SUM(CASE WHEN d.estado_material = 'contaminado' THEN d.peso_kg ELSE 0 END)
                  / SUM(d.peso_kg) AS DECIMAL(5,1))                                 AS pct_contaminado,
       (SELECT STRING_AGG(x.nombre, ', ') WITHIN GROUP (ORDER BY x.nombre)
          FROM (SELECT DISTINCT m2.nombre
                  FROM recolecciones r2
                  JOIN recoleccion_detalles d2 ON d2.recoleccion_id = r2.id
                  JOIN tipos_material m2       ON m2.id = d2.tipo_material_id
                 WHERE r2.empresa_id = e.id
                   AND r2.estado = 'completada'
                   AND r2.fecha_programada >= DATEADD(DAY, -90, CAST(GETDATE() AS DATE))
                   AND (d2.estado_material = 'contaminado' OR m2.es_peligroso = 1)) x) AS materiales_problema
  FROM recolecciones r
  JOIN empresas_afiliadas e   ON e.id = r.empresa_id
  JOIN recoleccion_detalles d ON d.recoleccion_id = r.id
  JOIN tipos_material m       ON m.id = d.tipo_material_id
 WHERE r.estado = 'completada'
   AND r.fecha_programada >= DATEADD(DAY, -90, CAST(GETDATE() AS DATE))
 GROUP BY e.id, e.razon_social, e.contacto_nombre, e.telefono
HAVING SUM(CASE WHEN d.estado_material = 'contaminado' OR m.es_peligroso = 1 THEN d.peso_kg ELSE 0 END) > 0
 ORDER BY kg_contaminados DESC, kg_peligrosos DESC;

-- -----------------------------------------------------------------------------
-- Consulta 14. Precio promedio pagado por kilo según la categoría del material.
-- (equivale a "costo promedio de consultas por especialidad")
-- Promedio ponderado: valor total / kilos totales.
-- -----------------------------------------------------------------------------
SELECT m.categoria,
       COUNT(*)                                                       AS registros,
       SUM(d.peso_kg)                                                 AS kg_totales,
       CAST(SUM(d.valor_total) AS DECIMAL(16,2))                      AS valor_total_bs,
       CAST(SUM(d.valor_total) / SUM(d.peso_kg) AS DECIMAL(12,4))     AS precio_promedio_kg,
       CAST(100.0 * SUM(d.valor_total) / SUM(SUM(d.valor_total)) OVER () AS DECIMAL(5,1)) AS pct_del_valor
  FROM recoleccion_detalles d
  JOIN recolecciones r  ON r.id = d.recoleccion_id
  JOIN tipos_material m ON m.id = d.tipo_material_id
 WHERE r.estado = 'completada'
 GROUP BY m.categoria
 ORDER BY valor_total_bs DESC;

-- -----------------------------------------------------------------------------
-- Consulta 15. Personal por rol con totales por estado (activo, bloqueado,
-- inactivo), con subtotal general al final (GROUPING SETS).
-- (equivale a "personal por turno con totales por cargo")
-- -----------------------------------------------------------------------------
SELECT COALESCE(r.nombre, '*** TOTAL GENERAL ***')                  AS rol,
       COUNT(u.id)                                                  AS personas,
       SUM(CASE WHEN u.estado = 'activo'    THEN 1 ELSE 0 END)      AS activos,
       SUM(CASE WHEN u.estado = 'bloqueado' THEN 1 ELSE 0 END)      AS bloqueados,
       SUM(CASE WHEN u.estado = 'inactivo'  THEN 1 ELSE 0 END)      AS inactivos
  FROM roles r
  LEFT JOIN usuarios u ON u.rol_id = r.id AND u.empresa_id IS NULL
 WHERE r.nombre <> 'Empresa afiliada'
 GROUP BY GROUPING SETS ((r.id, r.nombre), ())
 ORDER BY GROUPING(r.id), r.id;


-- =============================================================================
-- 9. VERIFICACIÓN FINAL (cantidad de filas por tabla)
-- =============================================================================
SELECT 'roles' AS tabla, COUNT(*) AS filas FROM roles
UNION ALL SELECT 'permisos',             COUNT(*) FROM permisos
UNION ALL SELECT 'rol_permiso',          COUNT(*) FROM rol_permiso
UNION ALL SELECT 'empresas_afiliadas',   COUNT(*) FROM empresas_afiliadas
UNION ALL SELECT 'usuarios',             COUNT(*) FROM usuarios
UNION ALL SELECT 'tipos_material',       COUNT(*) FROM tipos_material
UNION ALL SELECT 'precios_material',     COUNT(*) FROM precios_material
UNION ALL SELECT 'recolecciones',        COUNT(*) FROM recolecciones
UNION ALL SELECT 'recoleccion_detalles', COUNT(*) FROM recoleccion_detalles
UNION ALL SELECT 'limpiezas',            COUNT(*) FROM limpiezas
UNION ALL SELECT 'pagos',                COUNT(*) FROM pagos
UNION ALL SELECT 'reportes_mensuales',   COUNT(*) FROM reportes_mensuales
UNION ALL SELECT 'reporte_detalles',     COUNT(*) FROM reporte_detalles
UNION ALL SELECT 'auditoria',            COUNT(*) FROM auditoria
UNION ALL SELECT 'sesiones',             COUNT(*) FROM sesiones;
GO
