from unittest import TestCase
from pine_runtime import Bar, PineRuntime


class BuiltInTrueRangeTests(TestCase):
    def test_conditional_variable_uses_previous_chart_close(self):
        s = '''//@version=6
indicator("range")
float x = bar_index % 2 == 0 ? ta.tr : na
plot(x)
plot(ta.tr[1], "previous")
'''
        e=PineRuntime(s)
        cases=((0,10,11,9,10),(1,20,21,19,20),(2,22,23,21,22),(3,24,24,24,24))
        got=[]
        for n,o,h,l,c in cases:
            got.append(dict(e.step(Bar(n*60000,(n+1)*60000,o,h,l,c,1)).plots))
        self.assertEqual(got,[{"Plot":None,"previous":None},{"Plot":None,"previous":None},
                              {"Plot":3,"previous":11},{"Plot":None,"previous":3}])

    def test_open_tick_range_keeps_previous_committed_close(self):
        s='//@version=6\nindicator("range")\nplot(ta.tr)'
        e=PineRuntime(s)
        e.step(Bar(0,60,10,10,10,10,1))
        b=lambda h,c:Bar(60,120,15,h,14,c,1)
        self.assertEqual(e.step(b(16,15),mode="realtime",confirmed=False).plots[0][1],6)
        self.assertEqual(e.step(b(17,16),mode="realtime",confirmed=True).plots[0][1],7)
        self.assertEqual(e.step(Bar(120,180,19,20,18,19,1),mode="realtime").plots[0][1],4)
