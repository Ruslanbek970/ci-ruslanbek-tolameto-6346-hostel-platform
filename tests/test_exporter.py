from app.cw_exporter import p95


def test_p95_interpolates_histogram():
    # 100 requests: 90 under 0.1 s, 10 between 0.1 and 0.5 s
    buckets = {0.05: 50.0, 0.1: 90.0, 0.5: 100.0, float("inf"): 100.0}
    v = p95(buckets)
    assert 0.1 < v < 0.5


def test_p95_empty():
    assert p95({}) is None
    assert p95({0.1: 0.0, float("inf"): 0.0}) is None
