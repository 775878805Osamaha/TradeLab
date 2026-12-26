# Canceling a pending cTrader connection in Preview

The Account Center separates canceling a pending connection from disconnecting
a locally linked account or retiring its server session. The pending action
invalidates the in-memory operation immediately and waits for the queued
secure-store deletion. This retires the locally held return verifier after
any already queued write. Only successful deletion re-enables Connect. If the
store fails, the UI offers retry and never claims the local data was erased.
The active controller rejects stale returns during and after cancellation.
Failure to clear storage does not establish what survives a process restart.

The action does not send a revocation request and does not claim to end a
server session. A linked/selected account keeps its separate local and server
retirement actions. AR/EN widget tests use a mocked readiness response,
browser launcher and device store, including a delayed failed deletion and a
successful retry. The only expected request is synthetic readiness; the
provider, production gateway and real cTrader account are not contacted.
