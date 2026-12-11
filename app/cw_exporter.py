"""Small in-cluster exporter: app /metrics + HPA/pod state -> CloudWatch custom metrics.

Runs as its own Deployment (k8s/platform/metrics-exporter.yaml) from the app image.
Every INTERVAL seconds it scrapes /metrics of every ready app pod, turns counter deltas
into RED metrics (RequestRate, ErrorRate5xx, LatencyP95Ms), reads the HPA and pod restart
counts from the Kubernetes API and calls PutMetricData with the node's instance role.
"""

import json
import logging
import os
import ssl
import time
import urllib.request

from prometheus_client.parser import text_string_to_metric_families

log = logging.getLogger("cw_exporter")
SA = "/var/run/secrets/kubernetes.io/serviceaccount"
API = "https://kubernetes.default.svc"


def k8s_get(path: str) -> dict:
    with open(f"{SA}/token") as f:
        token = f.read()
    ctx = ssl.create_default_context(cafile=f"{SA}/ca.crt")
    req = urllib.request.Request(API + path, headers={"Authorization": f"Bearer {token}"})  # noqa: S310 (fixed https URL)
    with urllib.request.urlopen(req, context=ctx, timeout=5) as r:  # noqa: S310
        return json.load(r)


def scrape(ip: str) -> tuple[float, float, dict[float, float]]:
    """Return (requests_total, requests_5xx, latency buckets {le: count}) of one pod."""
    with urllib.request.urlopen(f"http://{ip}:8000/metrics", timeout=3) as r:
        text = r.read().decode()
    total = errors = 0.0
    buckets: dict[float, float] = {}
    for fam in text_string_to_metric_families(text):
        for s in fam.samples:
            if s.name == "http_requests_total" and s.labels.get("route") != "/metrics":
                total += s.value
                if s.labels.get("status", "").startswith("5"):
                    errors += s.value
            elif s.name == "http_request_duration_seconds_bucket" and s.labels.get("route") not in ("/metrics",):
                le = float(s.labels["le"])
                buckets[le] = buckets.get(le, 0.0) + s.value
    return total, errors, buckets


def p95(buckets: dict[float, float]) -> float | None:
    if not buckets:
        return None
    items = sorted(buckets.items())
    total = items[-1][1]
    if total <= 0:
        return None
    rank = 0.95 * total
    prev_le, prev_c = 0.0, 0.0
    for le, c in items:
        if c >= rank:
            if le == float("inf"):
                return prev_le
            span = c - prev_c
            return prev_le + (le - prev_le) * ((rank - prev_c) / span if span else 1.0)
        prev_le, prev_c = le, c
    return prev_le


def main() -> None:  # pragma: no cover - needs a cluster
    import boto3

    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(message)s")
    ns = os.environ.get("NAMESPACE", "hostel")
    cw_ns = os.environ["CW_NAMESPACE"]
    interval = int(os.environ.get("INTERVAL", "60"))
    cw = boto3.client("cloudwatch")
    last: dict[str, tuple[float, float, dict[float, float]]] = {}
    dims = [{"Name": "Deployment", "Value": "campus-app"}]

    while True:
        started = time.time()
        try:
            pods = k8s_get(f"/api/v1/namespaces/{ns}/pods?labelSelector=app.kubernetes.io/name%3Dcampus-app")["items"]
            hpa = k8s_get(f"/apis/autoscaling/v2/namespaces/{ns}/horizontalpodautoscalers/campus-app")
            ready = restarts = 0
            d_total = d_err = 0.0
            d_buckets: dict[float, float] = {}
            current: dict[str, tuple[float, float, dict[float, float]]] = {}
            for p in pods:
                statuses = p["status"].get("containerStatuses", [])
                restarts += sum(c.get("restartCount", 0) for c in statuses)
                if not statuses or not all(c.get("ready") for c in statuses) or "podIP" not in p["status"]:
                    continue
                ready += 1
                name = p["metadata"]["name"]
                try:
                    cur = scrape(p["status"]["podIP"])
                except Exception as exc:
                    log.warning("scrape %s failed: %s", name, exc)
                    continue
                current[name] = cur
                prev = last.get(name)
                if prev and cur[0] >= prev[0]:  # no counter reset
                    d_total += cur[0] - prev[0]
                    d_err += cur[1] - prev[1]
                    for le, c in cur[2].items():
                        d_buckets[le] = d_buckets.get(le, 0.0) + c - prev[2].get(le, 0.0)
            last = current
            st = hpa.get("status", {})
            data = [
                {"MetricName": "ReadyPods", "Value": ready, "Unit": "Count"},
                {"MetricName": "PodRestarts", "Value": restarts, "Unit": "Count"},
                {"MetricName": "HpaCurrentReplicas", "Value": st.get("currentReplicas", 0), "Unit": "Count"},
                {"MetricName": "HpaDesiredReplicas", "Value": st.get("desiredReplicas", 0), "Unit": "Count"},
                {"MetricName": "RequestRate", "Value": d_total / interval, "Unit": "Count/Second"},
                {"MetricName": "ErrorRate5xx", "Value": d_err / interval, "Unit": "Count/Second"},
            ]
            lat = p95(d_buckets)
            if lat is not None and d_total > 0:
                data.append({"MetricName": "LatencyP95Ms", "Value": lat * 1000, "Unit": "Milliseconds"})
            for m in data:
                m["Dimensions"] = dims
            cw.put_metric_data(Namespace=cw_ns, MetricData=data)
            log.info("published %s", {m["MetricName"]: round(m["Value"], 3) for m in data})
        except Exception as exc:
            log.error("cycle failed: %s", exc)
        time.sleep(max(1.0, interval - (time.time() - started)))


if __name__ == "__main__":  # pragma: no cover
    main()
