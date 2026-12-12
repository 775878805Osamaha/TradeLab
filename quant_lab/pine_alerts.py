"""Internal Pine alert receipts. No TradingView configuration or delivery service."""
from dataclasses import dataclass

ALERT_FREQUENCIES = {
    "alert.freq_all": "all",
    "alert.freq_once_per_bar": "once_per_bar",
    "alert.freq_once_per_bar_close": "once_per_bar_close",
}


@dataclass(frozen=True)
class AlertEvent:
    kind: str
    bar_open_ms: int
    bar_close_ms: int
    confirmed: bool
    site: tuple[int, int]
    message: str
    frequency: str | None = None
    title: str | None = None


class AlertIteration:
    """Pending internal receipts for one evaluation, committed only on success."""
    def __init__(self, bar, realtime, confirmed, once_already):
        self.bar=bar
        self.realtime=realtime
        self.confirmed=confirmed
        self.once_already=once_already
        self.events=[]

    def emit(self, message, freq, site):
        if type(message) is not str or len(message)>4096 or freq not in ALERT_FREQUENCIES.values():
            raise ValueError("alert requires a bounded message and supported frequency")
        if not self.realtime:
            return
        if freq=="once_per_bar":
            if self.once_already:
                return
            self.once_already=True
        if freq=="once_per_bar_close" and not self.confirmed:
            return
        self.record("alert",site,message,freq)

    def condition(self, value, title, message, site):
        if type(value) is not bool or type(title) is not str or type(message) is not str:
            raise ValueError("alertcondition requires a boolean and literal strings")
        if self.realtime and value:
            # Condition observation, not an external subscription with user-selected frequency.
            self.record("condition_observation",site,message,None,title)

    def record(self, kind, site, message, freq=None, title=None):
        if len(self.events)>=10000:
            raise ValueError("per-iteration alert receipt limit exceeded")
        self.events.append(AlertEvent(kind,self.bar.time,self.bar.time_close,self.confirmed,
                                      site,message,freq,title))
