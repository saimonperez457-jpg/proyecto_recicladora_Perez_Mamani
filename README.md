# Proyecto Final INF-312 — Base de Datos

## Sistema de gestión de una empresa recicladora: RecicladoraSys

| | |
|---|---|
| **Universidad** | Universidad Autónoma "Gabriel René Moreno" |
| **Materia** | INF-312 Base de Datos |
| **Estudiante** | Simon Perez Mamani |
| **Modalidad** | Individual |
| **Motor** | PostgreSQL 14 o superior (probado en PostgreSQL 17) |

## Contenido de la entrega

```
proyecto_recicladora_Perez_Mamani/
├── README.md                        ← este documento: caso, actores y reglas de negocio
├── fase1/                           Diseño conceptual + lógico
│   ├── DOCUMENT_TECNICO_FASE1.docx  ← documento técnico: caso, diagrama UML, mapeo y normalización
│   ├── DOCUMENT_TECNICO_FASE1.pdf     (el mismo documento, en PDF)
│   └── Diagrama de clases - Modelo conceptual.png  ← diagrama de clases UML (Enterprise Architect)
└── fase2/                           Implementación SQL + consultas
    ├── recicladora.sql              ← script ejecutable: DDL, DML, funciones, vistas y 15 consultas
    └── Informe de consultas - Fase 2.pdf  ← resultado real de cada consulta y de las vistas
```

## Correspondencia con lo que pide el proyecto

| Requerimiento | Dónde está | Cumplimiento |
|---|---|---|
| R1. Diagrama de clases UML: clases, atributos con tipo y PK, relaciones y multiplicidades | `fase1/Diagrama de clases - Modelo conceptual.png` | 16 clases. Incluye asociación, agregación (Rol ◇ Permiso), composición (4) y generalización (Usuario → Trabajador, CuentaEmpresa) |
| R2. Mapeo objeto-relacional con notación `TABLA(atributo {PK}, … {FK→…})` | `fase1/DOCUMENT_TECNICO_FASE1.docx`, sección 1.8 | 15 tablas con PK, FK y restricciones de cada columna |
| R3. Normalización hasta 3FN en 4 pasos | `fase1/DOCUMENT_TECNICO_FASE1.docx`, sección 1.9 | Dependencias funcionales → 1FN → 2FN → 3FN, con verificación de cada tabla |
| R4. DDL: tipos, PK, FK con ON DELETE/ON UPDATE, CHECK, DEFAULT, índices | `fase2/recicladora.sql`, secciones 1 a 3 | 22 FK con política explícita, 45 CHECK y 21 índices (3 de ellos únicos parciales) |
| R5. Datos de prueba con mínimos y casos límite | `recicladora.sql`, sección 5 | 15 empresas, 18 usuarios, 20 materiales, 32 recolecciones (3 en curso), 20 pagos, 13 limpiezas |
| R6. 15 consultas comentadas y validadas | `recicladora.sql`, sección 8, e `Informe de consultas - Fase 2.pdf` | Las 15, con su resultado y su validación |
| R7. Mínimo 3 vistas | `recicladora.sql`, sección 4 | 4 vistas |
| Criterio: el script se ejecuta de inicio a fin sin errores en una base vacía | — | Probado dos veces seguidas sobre una base nueva |
| Extra | `recicladora.sql`, secciones 3 y 7 | 3 triggers, 2 funciones de reportes y 8 pruebas automáticas de integridad |

### Datos mínimos pedidos y su equivalente en este caso

| El caso del hospital pide | Equivalente en la recicladora | Cargado |
|---|---|---|
| 5 médicos con especialidades distintas | Trabajadores que ejecutan recolecciones, con roles distintos | 7 pueden ejecutar recolecciones (Supervisor, 4 Recolectores, uno de ellos inactivo, Conductor y Operario de pesaje). En total, 15 trabajadores en 12 roles |
| 15 pacientes | Empresas afiliadas (clientes) | 15 |
| 20 consultas | Recolecciones | 32 |
| 3 hospitalizaciones activas | Recolecciones en curso (`en_ruta`) | 3 |
| 20 medicamentos | Tipos de material | 20 |
| Casos límite (stock mínimo, camas disponibles…) | Material sin precio vigente, vehículo libre, empresa suspendida, inactiva y sin recolecciones, usuario bloqueado e inactivo, pagos pendiente, vencido, rechazado y reembolsado, limpiezas sin cerrar o sin EPP | Todos |

## Cómo ejecutar el script

### Con psql

```bash
psql -U postgres -c "CREATE DATABASE recicladora_inf312"
psql -U postgres -d recicladora_inf312 -v ON_ERROR_STOP=1 -f fase2/recicladora.sql
```

### Con pgAdmin

1. Crear una base de datos vacía, por ejemplo `recicladora_inf312`.
2. Abrir **Query Tool** sobre esa base, cargar `fase2/recicladora.sql` y ejecutarlo completo (F5).
3. Para consultar después, ejecutar primero `SET search_path TO recicladora;`.

El script crea todo dentro del esquema `recicladora`. Se puede ejecutar varias veces: al inicio borra y vuelve a crear ese esquema, sin tocar nada más de la base. Las fechas de los datos de prueba son relativas al día de ejecución, para que las consultas de "hoy" y "último mes" siempre tengan resultados.

---

## 1. Descripción del caso

Una **empresa recicladora** de Santa Cruz de la Sierra recoge material reciclable (plástico, papel, vidrio, metal y otros) en las instalaciones de **empresas afiliadas**: comercios, colegios, clínicas, industrias, etc. Hoy lleva el control en planillas de papel. Por eso pierde el historial de precios, los totales no cuadran y no sabe cuántos kilos recicla cada cliente.

La base de datos debe gestionar:

- las **empresas afiliadas** y sus pagos (afiliación, mensualidad y servicios);
- el **personal**, con distintos roles y permisos de acceso al sistema;
- el **catálogo de materiales** y su **historial de precios** por kilo;
- las **recolecciones**: programación, ejecución, pesaje de cada material y su valor;
- las **tareas de limpieza** de la planta, los vehículos y el centro de acopio;
- los **reportes mensuales** de kilos, valor y tasa de reciclaje;
- una **bitácora de auditoría** de todo lo que ocurre en el sistema.

## 2. Actores

| Actor | Qué hace |
|---|---|
| **Administrador del sistema** | Gestiona roles, personal, empresas, materiales y precios. Es el único que aprueba materiales, reembolsa pagos y consulta la auditoría |
| **Supervisor de operaciones** | Programa, supervisa y cancela recolecciones. Ve todas las limpiezas y los reportes generales |
| **Recolector, Conductor y Operario de pesaje** | Ejecutan las recolecciones que tienen asignadas y registran el peso de cada material |
| **Ayudante, Operario de clasificación y de prensado** | Personal de apoyo en planta. Pueden proponer materiales nuevos |
| **Operarios de limpieza** (planta, vehículos, centro de acopio) | Registran y cierran sus tareas de limpieza |
| **Encargado de higiene y seguridad** | Controla todas las limpiezas y el uso del equipo de protección personal (EPP) |
| **Empresa afiliada** (cliente) | Consulta sus recolecciones, su panel y sus reportes. Paga sus servicios |

## 3. Reglas de negocio

### Empresas afiliadas
1. Cada empresa se identifica por su **NIT**, que es único.
2. Una empresa está **activa**, **suspendida** o **inactiva**. Solo a las activas se les programan recolecciones.
3. Una empresa con historial (recolecciones, pagos o cuentas) **no se elimina**: se desactiva.
4. Una empresa puede tener una o varias **cuentas de acceso** al sistema.

### Personal, roles y permisos
5. Cada persona tiene un **CI** y un **correo** únicos, y **un solo rol**.
6. Un rol agrupa varios **permisos**, y un permiso puede estar en varios roles.
7. Una cuenta se **bloquea** tras 5 intentos fallidos de inicio de sesión. Una cuenta bloqueada o inactiva no puede ingresar.
8. La contraseña nunca se guarda: se guarda su **hash** (bcrypt). Los tokens de sesión también se guardan como hash (SHA-256) y vencen.

### Materiales y precios
9. Un trabajador puede **proponer** un material nuevo. Solo el administrador lo **aprueba** o **rechaza**.
10. Cada material tiene un **historial de precios** por kilo, con fecha de inicio y de fin. En cada momento hay **un solo precio vigente**.
11. Los materiales peligrosos (baterías, aparatos electrónicos) se marcan como tales.

### Recolecciones
12. Cada recolección tiene un **folio** único con el formato `REC-AAAA-000001`.
13. Se programa para **una empresa**, en **una fecha**, con **un trabajador responsable** y un vehículo. Necesita una dirección o coordenadas.
14. Sus estados son: **programada → en ruta → completada**. Antes de completarse se puede **cancelar** indicando el motivo.
15. En cada recolección se registra el **peso** (mayor que cero) y el **estado** (limpio, mixto o contaminado) de cada material. Un material aparece **una sola vez** por recolección.
16. El precio de cada material se **congela** con el valor vigente el día de la recolección. Si el precio cambia después, lo recolectado no cambia de valor.
17. Los **totales** de kilos y de valor de una recolección son siempre la suma de sus materiales.
18. **No se puede completar** una recolección sin materiales registrados.

### Limpiezas
19. Cada operario registra sus limpiezas: área, tipo de tarea, fecha, horas, productos utilizados y si verificó su EPP. Una limpieza sin hora de fin está **pendiente**.

### Pagos
20. Los conceptos de pago son: **afiliación**, **mensualidad** y **servicio de recolección**. Solo este último puede vincularse a una recolección.
21. Cada intento de pago tiene una **referencia única**, para que nunca se cobre dos veces.
22. Un pago está **pendiente**, **aprobado**, **rechazado** o **reembolsado**. Solo un pago aprobado se reembolsa.

### Reportes
23. Cada mes se genera un **reporte general** y uno **por cada empresa** con recolecciones completadas: kilos, valor y tasa de reciclaje por material.
24. La **tasa de reciclaje** es el porcentaje de kilos limpios o mixtos sobre el total. El material contaminado no se considera recuperado.
25. Los reportes de meses cerrados son **inmutables**: no se regeneran.

### Auditoría
26. Se registran los inicios de sesión (exitosos y fallidos), los bloqueos, los accesos denegados y los cambios de datos.
27. La bitácora es de **solo inserción**: nadie puede modificarla ni borrarla.

## 4. Hitos del semestre

| Semana | Hito | Entregable de este proyecto |
|---|---|---|
| 2 | Alcance, actores y reglas de negocio | Secciones 1 a 3 de este README |
| 5 | Diagrama UML consolidado | `fase1/Diagrama de clases - Modelo conceptual.png` |
| 8 | Esquema relacional con PK/FK y restricciones | `fase1/DOCUMENT_TECNICO_FASE1.docx`, sección 1.8 |
| 12 | DDL + DML + consultas base | `fase2/recicladora.sql` |
| 14 | Verificación de normalización | `fase1/DOCUMENT_TECNICO_FASE1.docx`, sección 1.9 |
| 15 | Entrega y defensa final | Esta carpeta completa |

## 5. Relación con el sistema web

Esta base de datos es la de **RecicladoraSys**, un sistema web completo (API REST en Laravel y una interfaz en React) que usa este mismo modelo de 15 tablas. Para la materia, el modelo se presenta como un script SQL independiente que no necesita el sistema web. Hay dos diferencias, ambas para que el modelo sea más claro:

- La tabla de sesiones del sistema web (`personal_access_tokens`, propia del framework) aquí se llama `sesiones` y tiene una clave foránea directa a `usuarios`.
- Aquí se agregaron restricciones `CHECK` y un trigger de reglas de negocio que en el sistema web también valida la aplicación.
