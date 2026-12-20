"""Optional offline ARCH and Gaussian HMM research on contiguous, closed returns.

Inputs are decimal returns, internal variance is in percent squared. Only the
training prefix is fitted. No account, order, final-test or parameter-search API.
"""
from math import isfinite, pi
from importlib.metadata import version


def _returns(values, minimum=1):
    import numpy as np
    if not minimum <= len(values) <= 100000 or any(
            isinstance(x, (bool, str)) or not isinstance(x, (int, float))
            or not isfinite(x) or not -1 < x <= 10 for x in values):
        raise ValueError("invalid return window")
    return np.asarray(values, dtype=float) * 100


def volatility(train):
    import numpy as np
    from arch import arch_model
    values = _returns(train, 250)
    if float(values.std()) < 1e-8:
        raise ValueError("flat training window")
    results = {}
    for name, vol, o, q in (("ARCH", "ARCH", 0, 0), ("GARCH", "GARCH", 0, 1),
                             ("EGARCH", "EGARCH", 0, 1), ("GJR-GARCH", "GARCH", 1, 1)):
        try:
            fit = arch_model(values, mean="Zero", vol=vol, p=1, o=o, q=q,
                             rescale=False).fit(disp="off", update_freq=0, show_warning=False)
            if fit.convergence_flag != 0 or not np.isfinite(fit.params).all():
                results[name] = {"status":"nonconverged", "optimizer_code":int(fit.convergence_flag)}
                continue
            coeff = fit.params.to_dict()
            persistence = (abs(coeff["beta[1]"]) if name == "EGARCH" else
                coeff["alpha[1]"] + coeff.get("beta[1]", 0) + .5 * coeff.get("gamma[1]", 0))
            if not 0 <= persistence < 1:
                results[name] = {"status":"unstable", "persistence":persistence, "parameters":coeff}
                continue
            variance = float(fit.forecast(horizon=1, reindex=False).variance.iloc[-1, 0])
            if not isfinite(variance) or variance <= 0:
                raise ValueError("invalid variance")
            results[name] = dict(status="ok", next_sigma=variance**.5/100,
                                 persistence=persistence, parameters=coeff)
        except (ValueError, ArithmeticError, np.linalg.LinAlgError, RuntimeError):
            results[name] = {"status":"estimation_failed"}
    return dict(models=results, observations=len(train), arch=version("arch"),
                baseline_sigma=float(np.mean(values**2)**.5 / 100), unit="decimal_return")


def filtered(state, values):
    """Posterior after each new observation. Never backtrack over earlier rows."""
    import numpy as np
    x = _returns(values)
    means = np.asarray(state["means"])
    variances = np.asarray(state["variances"])
    trans = np.asarray(state["transition"])
    prior = np.asarray(state["prior"])
    n = len(means)
    if (n != 3 or trans.shape != (n,n) or prior.shape != (n,) or variances.shape != (n,)
            or not all(np.isfinite(a).all() for a in (means,variances,trans,prior))
            or np.any(variances <= 0) or np.any(trans < 0) or np.any(prior < 0)
            or not np.allclose(trans.sum(axis=1), 1) or not np.isclose(prior.sum(), 1)):
        raise ValueError("invalid HMM checkpoint")
    rows = []
    for value in x:
        density = -.5 * (np.log(2*pi*variances) + (value-means)**2/variances)
        logp = np.full(n, -np.inf)
        np.log(prior, out=logp, where=prior>0)
        weights = logp + density
        posterior = np.exp(weights-weights.max())
        posterior /= posterior.sum()
        if not np.isfinite(posterior).all():
            raise ValueError("unavailable filtered state")
        rows.append(posterior.tolist())
        prior = posterior @ trans
    return rows, dict(state, prior=prior.tolist())


def regimes(train, *, seed=61):
    import numpy as np
    from hmmlearn.hmm import GaussianHMM
    x = _returns(train, 250)
    if x.std() < 1e-8:
        raise ValueError("flat training window")
    model = GaussianHMM(n_components=3, covariance_type="diag", n_iter=250,
                        random_state=seed, tol=1e-4)
    model.fit(x[:,None])
    history = list(model.monitor_.history)
    delta = float(history[-1]-history[-2]) if len(history)>1 else None
    if delta is None or not isfinite(delta) or not 0 <= delta < model.tol:
        return dict(status="nonconverged", iterations=len(history),
                    delta=delta if delta is not None and isfinite(delta) else None)
    score = float(model.score(x[:,None]))
    if not isfinite(score):
        return dict(status="invalid_score")
    iterations = len(history)
    means = model.means_.ravel()
    var = model.covars_.ravel()
    # Economically interpretable labels depend on training parameters only.
    labels = [dict(direction="bull" if mu > .1*sd else "bear" if mu < -.1*sd else "sideways",
                   volatility="high" if sd > x.std() else "low")
              for mu, sd in zip(means, np.sqrt(var))]
    initial = dict(means=means.tolist(), variances=var.tolist(),
                   transition=model.transmat_.tolist(), prior=model.startprob_.tolist())
    history, state = filtered(initial, train)
    if not np.allclose(history[-1], model.predict_proba(x[:,None])[-1], atol=1e-8, rtol=0):
        raise ValueError("endpoint mismatch")
    return dict(status="ok", labels=labels, checkpoint=state, score=score,
                iterations=iterations, delta=delta, seed=seed,
                hmmlearn=version("hmmlearn"), observations=len(train))


def evaluate_development(bars, *, planned_bars, embargo=0):
    """Only accept pre-separated 80% development windows, never full datasets."""
    if (type(planned_bars) is not int or not 500 <= planned_bars <= 100000
            or len(bars) != planned_bars*4//5 or type(embargo) is not int or embargo < 0):
        raise ValueError("development partition required")
    end = planned_bars*3//5
    if end + embargo >= len(bars):
        raise ValueError("empty validation")
    step = bars[0].close_time - bars[0].time
    for i,b in enumerate(bars):
        if (b.time.utcoffset() is None or b.close_time <= b.time or b.close_time-b.time != step
                or not isfinite(b.close) or b.close <= 0 or i and bars[i-1].close_time != b.time):
            raise ValueError("invalid grid or observation")
    returns = [b.close/a.close-1 for a,b in zip(bars,bars[1:])]
    train = returns[:end-1]
    model = training_consensus(train)
    out = dict(training_bars=end, validation_bars=len(bars)-end-embargo, embargo=embargo,
               first_forecast=volatility(train), regime=model, role="research_only")
    if model["status"] == "ok":
        predictions, _ = filtered(model["checkpoint"], returns[end-1:])
        out["validation_posteriors"] = predictions[embargo:]
    return out


def warehouse_risk(warehouse, dataset_id, receipt_hash, *, embargo=0):
    """Compute an offline diagnostic only for the exact admitted 80% partition."""
    from market_data import MarketBar
    if not isinstance(receipt_hash, str) or not receipt_hash:
        raise ValueError("missing receipt pin")
    receipt = warehouse.receipt(dataset_id, expected_receipt_sha256=receipt_hash)
    planned = receipt["study_bars"]
    if receipt["partition"] != "development_only" or not 500 <= planned <= 100000:
        raise ValueError("outside bounded development scope")
    records = warehouse.query(dataset_id, limit=100000, expected_receipt_sha256=receipt_hash)
    bars = tuple(MarketBar(t,o,h,l,c,v,end) for t,end,o,h,l,c,v in records)
    result = evaluate_development(bars, planned_bars=planned, embargo=embargo)
    source = receipt["source"]
    return dict(result, dataset=dataset_id, receipt=receipt_hash,
                symbol=source["symbol"], provider=source["provider"], frame=source["timeframe"],
                validation_from=bars[result["training_bars"]+embargo].time.isoformat(),
                through=bars[-1].close_time.isoformat())


def training_consensus(train, seeds=(61, 73, 97)):
    """Select by training likelihood only. Report instability even on success."""
    import numpy as np
    diagnostics, candidates = [], []
    for seed in seeds:
        try:
            fit = regimes(train, seed=seed)
        except (ArithmeticError, ValueError, np.linalg.LinAlgError, RuntimeError):
            fit = dict(status="estimation_failed")
        diagnostics.append(dict(seed=seed, **{k: fit[k] for k in
            ("status", "iterations", "delta", "score", "labels") if k in fit}))
        if fit["status"] == "ok":
            candidates.append(fit)
    if not candidates:
        return dict(status="no_qualified_fit", diagnostics=diagnostics)
    def ordered(fit):
        return [fit["labels"][i] for i in np.argsort(fit["checkpoint"]["variances"])]
    best = max(candidates, key=lambda fit: fit["score"])
    return dict(best, diagnostics=diagnostics,
                qualified=len(candidates), selection="training_log_likelihood",
                labels_agree_by_variance=(all(ordered(fit) == ordered(best) for fit in candidates)
                                          if len(candidates) > 1 else None))
