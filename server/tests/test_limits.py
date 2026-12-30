from schnapp.limits import RateLimiter


def test_bucket_refills_evenly():
    now = [0.0]
    limiter = RateLimiter(60, lambda: now[0])
    assert [limiter.allow("a") for _ in range(61)] == [True] * 60 + [False]
    now[0] = 2
    assert [limiter.allow("a") for _ in range(3)] == [True, True, False]
    now[0] = 1000
    assert [limiter.allow("a") for _ in range(61)].count(True) == 60


def test_memory_is_bounded(monkeypatch):
    monkeypatch.setattr(RateLimiter, "MAX_KEYS", 3)
    limiter = RateLimiter(1)
    for key in "abcd":
        limiter.allow(key)
    assert len(limiter._buckets) == 3
