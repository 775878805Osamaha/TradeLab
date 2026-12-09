if barstate.isconfirmed and bar_index < 8
    log.info("OMXCONF1|" + str.tostring(bar_index) + "|" + str.tostring(time) + "|" + str.tostring(time_close) + "|" + str.tostring(ordinary) + "|" + str.tostring(prior) + "|" + str.tostring(ticks) + "|" + str.tostring(count) + "|" + str.tostring(head) + "|" + str.tostring(tail))
