import os
import json
import hashlib
from datetime import datetime, timezone, date, timedelta

import requests
import boto3

API_BASE = "https://apis.datos.gob.ar/series/api/series/"


def sha256_bytes(b: bytes) -> str:
    return hashlib.sha256(b).hexdigest()


def fetch_series_range(series_id: str, start_date: str, end_date: str, metadata_level: str) -> tuple[dict, str, int, bytes]:
    """
    Devuelve: (payload_json, request_url, http_status, raw_bytes)
    """
    params = {
        "ids": series_id,
        "start_date": start_date,
        "end_date": end_date,
        "format": "json",
        "metadata": metadata_level,
    }
    resp = requests.get(API_BASE, params=params, timeout=30)
    resp.raise_for_status()
    return resp.json(), resp.url, resp.status_code, resp.content


def fetch_latest_available(series_id: str, end_date: str, metadata_level: str, limit: int = 5) -> tuple[dict, str, int, bytes]:
    """
    Consulta 'lo último disponible' hasta end_date.
    OJO: no depende del lookback.
    """
    params = {
        "ids": series_id,
        "end_date": end_date,
        "sort": "desc",
        "limit": str(limit),
        "format": "json",
        "metadata": metadata_level,
    }
    resp = requests.get(API_BASE, params=params, timeout=30)
    resp.raise_for_status()
    return resp.json(), resp.url, resp.status_code, resp.content


def extract_daily_value(payload: dict, snapshot_date: str):
    """
    Extrae (rate_date, rate_value, is_fallback) desde payload["data"].

    - Busca exacto snapshot_date
    - Si no está, usa el último <= snapshot_date (fallback)
    """
    data_ = payload.get("data")
    if data_ is None or not isinstance(data_, list):
        raise ValueError("Respuesta sin 'data' o con formato inesperado.")

    if len(data_) == 0:
        raise ValueError("Respuesta con 'data' vacío (sin valores para el rango consultado).")

    if isinstance(data_[0], list):
        rows = data_

        # header
        first0 = str(rows[0][0]).lower()
        if first0 in ("date", "fecha"):
            rows = rows[1:]

        # exact match
        for r in rows:
            if len(r) >= 2 and str(r[0]) == snapshot_date and r[1] is not None:
                return str(r[0]), r[1], False

        # fallback último <= snapshot_date
        candidates = [(str(r[0]), r[1]) for r in rows if len(r) >= 2 and str(r[0]) <= snapshot_date and r[1] is not None]
        if candidates:
            d, v = candidates[-1]
            return d, v, True

    raise ValueError("No pude extraer valor diario de 'data'.")


def main():
    bucket = os.environ["S3_BUCKET"]

    region = os.getenv("AWS_REGION", os.getenv("AWS_DEFAULT_REGION", "sa-east-1"))
    snapshot_date = os.getenv("SNAPSHOT_DATE")
    series_id = os.getenv("SERIES_ID", "168.1_T_CAMBIOR_D_0_0_26")
    prefix = os.getenv("S3_PREFIX", "raw/fx").rstrip("/")
    metadata_level = os.getenv("METADATA", "none")

    lookback_days = int(os.getenv("LOOKBACK_DAYS", "7"))
    allow_fallback = os.getenv("ALLOW_FALLBACK", "false").lower() == "true"
    max_fallback_age_days = int(os.getenv("MAX_FALLBACK_AGE_DAYS", "7"))

    if not snapshot_date:
        snapshot_date = datetime.now().date().isoformat()

    sd = date.fromisoformat(snapshot_date)
    start_date = (sd - timedelta(days=lookback_days)).isoformat()

    fetched_at = datetime.now(timezone.utc).isoformat()

    # 1) Intento normal: rango corto hacia atrás
    payload, url, http_status, raw_bytes = fetch_series_range(
        series_id=series_id,
        start_date=start_date,
        end_date=snapshot_date,
        metadata_level=metadata_level,
    )

    # Si viene vacío, 2) intento fallback: pedir "lo último disponible" hasta snapshot_date
    data_len = len(payload.get("data", [])) if isinstance(payload.get("data", None), list) else None
    used_latest_endpoint = False

    if data_len == 0:
        used_latest_endpoint = True
        payload, url, http_status, raw_bytes = fetch_latest_available(
            series_id=series_id,
            end_date=snapshot_date,
            metadata_level=metadata_level,
            limit=10,
        )

    # Guard rail: si ni así hay data, fallar claro
    data_list = payload.get("data")
    if not isinstance(data_list, list) or len(data_list) == 0:
        raise ValueError(
            f"No hay datos disponibles para series_id={series_id} hasta end_date={snapshot_date}. "
            f"URL={url}"
        )

    # Extraer valor
    rate_date, rate_value, is_fallback = extract_daily_value(payload, snapshot_date)

    # Si el dato encontrado NO es de snapshot_date, es fallback
    if rate_date != snapshot_date:
        is_fallback = True

    # Política: si no permitís fallback, fallar
    if is_fallback and not allow_fallback:
        raise ValueError(
            f"No hay dato exacto para {snapshot_date}. Último disponible: {rate_date}. (ALLOW_FALLBACK=false)"
        )

    # Política: fallback demasiado viejo => fallar (aunque allow_fallback=true)
    if is_fallback:
        rd = date.fromisoformat(rate_date)
        age = (sd - rd).days
        if age > max_fallback_age_days:
            raise ValueError(
                f"Fallback demasiado viejo: snapshot_date={snapshot_date}, resolved_rate_date={rate_date} "
                f"(age_days={age} > MAX_FALLBACK_AGE_DAYS={max_fallback_age_days})."
            )

    # S3 keys
    base_key = f"{prefix}/snapshot_date={snapshot_date}"
    key_json = f"{base_key}/fx_usd_ars.json"
    key_csv  = f"{base_key}/fx_usd_ars_daily.csv"
    key_meta = f"{base_key}/_meta.json"

    # CSV simple
    csv_text = "rate_date,usd_ars_bna_sell,series_id,fx_is_fallback\n"
    csv_text += f"{rate_date},{rate_value},{series_id},{str(is_fallback).lower()}\n"

    meta = {
        "series_id": series_id,
        "snapshot_date": snapshot_date,
        "resolved_rate_date": rate_date,
        "fx_is_fallback": is_fallback,
        "lookback_days": lookback_days,
        "allow_fallback": allow_fallback,
        "max_fallback_age_days": max_fallback_age_days,
        "request_url": url,
        "http_status": http_status,
        "used_latest_endpoint": used_latest_endpoint,
        "fetched_at_utc": fetched_at,
        "sha256": sha256_bytes(raw_bytes),
    }

    s3 = boto3.client("s3", region_name=region)

    s3.put_object(Bucket=bucket, Key=key_json, Body=raw_bytes, ContentType="application/json")
    s3.put_object(Bucket=bucket, Key=key_csv,  Body=csv_text.encode("utf-8"), ContentType="text/csv")
    s3.put_object(Bucket=bucket, Key=key_meta, Body=json.dumps(meta, indent=2).encode("utf-8"), ContentType="application/json")

    print("OK")
    print(f"s3://{bucket}/{key_json}")
    print(f"s3://{bucket}/{key_csv}")
    print(f"s3://{bucket}/{key_meta}")


if __name__ == "__main__":
    main()