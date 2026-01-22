```mermaid
flowchart LR
  %% =========================
  %% FUENTES
  %% =========================
  subgraph Fuentes
    CSV["AB_NYC.csv (listings)"]
    FX["API Series (USD/ARS oficial)"]
  end

  %% =========================
  %% EXTRACCION + LANDING
  %% =========================
  EX["Extractor Python (Docker)"]
  S3[(AWS S3<br/>raw landing zone)]

  %% =========================
  %% DATA WAREHOUSE (RDS POSTGRES)
  %% =========================
  RDS[(AWS RDS PostgreSQL<br/>DW por schemas: raw/stg/core/gold)]

  %% =========================
  %% TRANSFORMACIONES (1 SOLO NODO)
  %% =========================
  ELT["ELT en PostgreSQL<br/>(SQL: STG -> CORE -> GOLD)"]

  %% =========================
  %% CAPAS (PARA ESTETICA Y CLARIDAD)
  %% =========================
  PRAW["Postgres schema: raw"]
  PSTG["Postgres schema: stg"]
  PCORE["Postgres schema: core"]
  PGOLD["Postgres schema: gold"]

  NB["Notebook / Dashboard (Jupyter)"]

  %% =========================
  %% ORQUESTACION / CI/CD
  %% =========================
  subgraph Orquestacion["Orquestacion (en EC2)"]
    AF["Airflow DAG diario"]
  end
  GH["GitHub Actions"]

  %% =========================
  %% FLUJO PRINCIPAL (MUY LIMPIO)
  %% =========================
  CSV --> EX
  FX --> EX

  EX -->|"raw files + metadata (snapshot_date)"| S3
  S3 -->|"load"| RDS

  RDS --> ELT
  ELT --> PSTG
  PSTG --> PCORE
  PCORE --> PGOLD
  PGOLD --> NB

  %% (raw schema como parte del DW, visualmente colgado del RDS)
  RDS --> PRAW
  PRAW --> PSTG

  %% =========================
  %% ORQUESTACION / CI (MINIMO)
  %% =========================
  GH -. "CI checks / build" .-> EX
  GH -. "CI checks" .-> AF
  AF -. "schedule/run" .-> ELT
  AF -. "schedule/run" .-> EX

  %% =========================
  %% ESTETICA POR CAPAS
  %% =========================
  classDef raw  fill:#EFEFEF,stroke:#444,stroke-width:1px;
  classDef stg  fill:#E8F1FF,stroke:#2B5DAA,stroke-width:1px;
  classDef core fill:#E9FFF1,stroke:#1F7A3A,stroke-width:1px;
  classDef gold fill:#FFF4CC,stroke:#B58B00,stroke-width:1px;
  classDef infra fill:#FFFFFF,stroke:#666,stroke-dasharray: 3 3;

  class PRAW raw;
  class PSTG stg;
  class PCORE core;
  class PGOLD gold;

  class S3 infra;
  class RDS infra;
  class AF infra;
  class GH infra;
  class ELT infra;
  class EX infra;
