"""Bounded Pine v6 color, input and string primitives, independent of chart/UI."""
from dataclasses import dataclass
from datetime import datetime, timedelta, timezone
from decimal import Decimal, InvalidOperation, ROUND_HALF_UP
from fractions import Fraction
import math
import re

from pine_collections import PineArray
from pine_timezone import EPOCH, epoch_ms, time_zone, unambiguous_local_ms

PRICE_AVERAGE_FIELDS = frozenset({"hl2", "hlc3", "ohlc4", "hlcc4"})
REQUEST_BAR_FIELDS = frozenset({"open", "high", "low", "close", "volume",
                                "time", "time_close", "bar_index"}) | PRICE_AVERAGE_FIELDS

# Keep TradingView's published decimal constants rather than deriving rphi
# from an already-rounded phi (the last bit can otherwise differ).
MATH_CONSTANTS = {"math.pi": math.pi, "math.e": math.e,
                  "math.phi": 1.6180339887498948, "math.rphi": 0.6180339887498948}
# These scalar float calls share the same finite/na handling and qualifier rules.
SCALAR_FLOAT_MATH = {f"math.{name}": (getattr(math, name), 1) for name in (
    "sqrt", "log", "log10", "exp", "sin", "cos", "tan", "asin", "acos", "atan",
)}
SCALAR_FLOAT_MATH["math.pow"] = (math.pow, 2)

MAX_STRING = 4096
NUMERIC = re.compile(r"[+-]?(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)(?:[eE][+-]?[0-9]+)?")
SESSION = re.compile(r"(?:[0-9]{4}-[0-9]{4})(?:,[0-9]{4}-[0-9]{4})*(?::[1-7]+)?")


@dataclass(frozen=True)
class PineColor:
    r: int
    g: int
    b: int
    a: int = 255

    @classmethod
    def hex(cls, source):
        if not isinstance(source,str) or re.fullmatch(r"#[0-9a-fA-F]{6}(?:[0-9a-fA-F]{2})?",source) is None:
            raise ValueError("expected #RRGGBB or #RRGGBBAA")
        return cls(*bytes.fromhex(source[1:]))

    def __post_init__(self):
        if any(type(x) is not int or not 0 <= x <= 255 for x in (self.r,self.g,self.b,self.a)):
            raise ValueError("color channels must be integers in [0,255]")


COLOR_CONSTANTS = {
    "color."+k: PineColor.hex("#"+v) for k,v in {
        "aqua":"00BCD4","black":"363A45","blue":"2196F3","fuchsia":"E040FB","gray":"787B86",
        "green":"4CAF50","lime":"00E676","maroon":"880E4F","navy":"311B92","olive":"808000",
        "orange":"FF9800","purple":"9C27B0","red":"F23645","silver":"B2B5BE","teal":"089981",
        "white":"FFFFFF","yellow":"FDD835"}.items()
}


# TradingView v5 -> v6 migration guide specifies these three changed values.
COLOR_CONSTANTS_V5 = COLOR_CONSTANTS | {
    "color.red": PineColor.hex("#FF5252"),
    "color.teal": PineColor.hex("#00897B"),
    "color.yellow": PineColor.hex("#FFEB3B"),
}


def _numeric(x):
    return (type(x) is int and -(2**63) <= x < 2**63
            or type(x) is float and math.isfinite(x))


def _ranged(x, maximum, label):
    if not _numeric(x) or not 0 <= x <= maximum:
        raise ValueError(f"{label} out of supported range")
    return Decimal(str(x))


def _nearest(x):
    return int(x.quantize(Decimal("1"),rounding=ROUND_HALF_UP))


def bind_args(args, kwargs, names, *, required=0, extras=()):
    if len(args) > len(names):
        raise ValueError("too many positional arguments")
    result = dict(zip(names,args))
    # Positional calls have no gaps: the count alone proves that the
    # required prefix is bound, without allocating a slice/generator.
    if not kwargs and required >= 0:
        if len(args) < min(required, len(names)):
            raise ValueError("missing required argument")
        return result
    for key,value in kwargs.items():
        if key in result or key not in names and key not in extras:
            raise ValueError(f"unknown or duplicate argument: {key}")
        result[key] = value
    if any(name not in result for name in names[:required]):
        raise ValueError("missing required argument")
    return result


def _gradient(value, bottom_value, top_value, bottom_color, top_color):
    """Bounded ascending linear RGBA gradient for v5 and v6."""
    numbers = (value, bottom_value, top_value)
    if any(n is not None and not _numeric(n) for n in numbers):
        raise ValueError("color.from_gradient requires finite numeric inputs")
    if any(c is not None and not isinstance(c, PineColor) for c in (bottom_color, top_color)):
        raise ValueError("color.from_gradient requires colors or na")
    if any(n is None for n in numbers):
        return None
    if bottom_value >= top_value:
        raise ValueError("color.from_gradient currently requires increasing bounds")
    if value <= bottom_value:
        return bottom_color
    if value >= top_value:
        return top_color
    if bottom_color is None and top_color is None:
        return None
    # Fade to transparency without introducing black into a single-color ramp.
    if bottom_color is None:
        bottom_color = PineColor(top_color.r, top_color.g, top_color.b, 0)
    if top_color is None:
        top_color = PineColor(bottom_color.r, bottom_color.g, bottom_color.b, 0)
    # Bounded native numbers. Avoid overflow across -1e308..1e308 or lost
    # resolution for adjacent 64-bit integers. Round each channel once.
    low = Fraction(bottom_value)
    mix = (Fraction(value) - low) / (Fraction(top_value) - low)
    part, whole = mix.numerator, mix.denominator

    def channel(a, b):
        weighted = a * (whole - part) + b * part
        return (2 * weighted + whole) // (2 * whole)

    return PineColor(*(channel(getattr(bottom_color, key), getattr(top_color, key))
                       for key in "rgba"))


def call_color(name,args,kwargs):
    if name == "from_gradient":
        return _gradient(**bind_args(args, kwargs, ("value", "bottom_value", "top_value",
                                                   "bottom_color", "top_color"), required=5))
    if name=="new":
        p=bind_args(args,kwargs,("color","transp"),required=2)
        c=p["color"]
        if c is None:
            return None
        if not isinstance(c,PineColor):
            raise ValueError("color.new requires color")
        r,g,b=c.r,c.g,c.b
    elif name=="rgb":
        p=bind_args(args,kwargs,("red","green","blue","transp"),required=3)
        if any(p[k] is None for k in ("red","green","blue")):
            return None
        r,g,b=(_nearest(_ranged(p[k],255,k)) for k in ("red","green","blue"))
    elif name in {"r","g","b","t"}:
        p=bind_args(args,kwargs,("color",),required=1)
        c=p["color"]
        if c is None:
            return None
        if not isinstance(c,PineColor):
            raise ValueError(f"color.{name} requires color")
        return (255-c.a)*100/255 if name=="t" else float(getattr(c,name))
    else:
        raise ValueError("unknown color call")
    if p.get("transp",0) is None:
        return None
    alpha=_nearest((100-_ranged(p.get("transp",0),100,"transparency"))*255/100)
    return PineColor(r,g,b,alpha)


def checked_string(x):
    if type(x) is not str or len(x)>MAX_STRING:
        raise ValueError("expected bounded string")
    return x


def _render(value, pattern=None):
    if value is None:
        return "NaN"
    if isinstance(value,PineColor):
        return "#{:02X}{:02X}{:02X}{:02X}".format(value.r,value.g,value.b,value.a)
    if type(value) is bool:
        return "true" if value else "false"
    if type(value) is str:
        return checked_string(value)
    if not _numeric(value):
        raise ValueError("unsupported string conversion")
    d=Decimal(str(value))
    if pattern is None or pattern=="":
        if not value:
            return "0"
        return checked_string(format(d.normalize(),"f"))
    if (type(pattern) is not str or not re.fullmatch(r"[#0]{1,16}(?:\.[#0]{1,16})?",pattern)):
        raise ValueError("unsupported number format")
    whole,_,decimals=pattern.partition(".")
    d=d.quantize(Decimal(1).scaleb(-len(decimals)),rounding=ROUND_HALF_UP)
    sign="-" if d<0 else ""
    left,_,right=format(abs(d),"f").partition(".")
    left=left.zfill(whole.count("0"))
    for i in range(len(decimals)-1,-1,-1):
        if decimals[i]=="#" and right.endswith("0"):
            right=right[:-1]
        else:
            break
    return sign+left+("."+right if right else "")


def _format_simple(args):
    if not args:
        raise ValueError("str.format requires a pattern")
    pattern=checked_string(args[0])
    if "'" in pattern:
        raise ValueError("quoted formatting patterns are not implemented")
    def replace(m):
        index=int(m[1])+1
        if index>=len(args):
            raise ValueError("str.format argument index out of range")
        return _render(args[index],m[2])
    slot=re.compile(r"\{[ \t]*([0-9]{1,3})[ \t]*(?:,[ \t]*number[ \t]*(?:,[ \t]*([#0.]+)[ \t]*)?)?\}")
    if "{" in slot.sub("",pattern) or "}" in slot.sub("",pattern):
        raise ValueError("unsupported formatting template")
    return checked_string(slot.sub(replace,pattern))


STRING_NAMES={"tostring","tonumber","format","split","replace","replace_all","repeat","trim","contains","length",
              "format_time","startswith","endswith","lower","upper","substring","pos"}
COLOR_NAMES={"new","rgb","from_gradient","r","g","b","t"}
INPUT_NAMES={"int","float","bool","string","color","symbol","timeframe","session","time"}


def call_string(name,args,kwargs, *, exchange_zone=None):
    if name=="format_time":
        p=bind_args(args,kwargs,("time","format","timezone"),required=1)
        stamp=p["time"]
        if stamp is None:
            return "NaN"
        if type(stamp) is not int:
            raise ValueError("str.format_time requires integer epoch milliseconds")
        zone=time_zone(checked_string(p.get("timezone",exchange_zone or "UTC")))
        try:
            dt=(EPOCH+timedelta(milliseconds=stamp)).astimezone(zone)
        except (ValueError,OverflowError) as err:
            raise ValueError("invalid timestamp") from err
        pattern=checked_string(p.get("format","yyyy-MM-dd'T'HH:mm:ssZ"))
        month_names="January February March April May June July August September October November December".split()
        week_names="Monday Tuesday Wednesday Thursday Friday Saturday Sunday".split()
        month=month_names[dt.month-1]
        weekday=week_names[dt.weekday()]
        day_of_year=dt.timetuple().tm_yday
        milli=dt.microsecond//1000
        formats={"yyyy":f"{dt.year:04d}","yy":f"{dt.year%100:02d}","y":str(dt.year),
                 "MMMM":month,"MMM":month[:3],"MM":f"{dt.month:02d}","M":str(dt.month),
                 "DDD":f"{day_of_year:03d}","DD":f"{day_of_year:02d}","D":str(day_of_year),
                 "dd":f"{dt.day:02d}","d":str(dt.day),
                 "HH":f"{dt.hour:02d}","H":str(dt.hour),
                 "hh":f"{dt.hour%12:02d}","h":str(dt.hour%12),
                 "a":"AM" if dt.hour<12 else "PM",
                 "mm":f"{dt.minute:02d}","m":str(dt.minute),
                 "ss":f"{dt.second:02d}","s":str(dt.second),
                 "SSS":f"{milli:03d}","SS":f"{milli:02d}","S":str(milli),
                 "EEEE":weekday,"EEE":weekday[:3],"EE":weekday[:3],"E":weekday[:3],
                 "Z":dt.strftime("%z")}
        chars=re.compile(r"'([^']*)'|([A-Za-z])\2*|([^A-Za-z']+)")
        out=[];i=0
        while i<len(pattern):
            m=chars.match(pattern,i)
            if m is None or m[2] and m[0] not in formats:
                raise ValueError("unsupported date-format pattern")
            out.append(m[1] if m[1] is not None else formats[m[0]] if m[2] else m[3])
            i=m.end()
        return checked_string("".join(out))
    if name=="format":
        if kwargs:
            raise ValueError("named str.format arguments are unsupported")
        return _format_simple(args)
    if name=="tostring":
        p=bind_args(args,kwargs,("value","format"),required=1)
        return _render(p["value"],p.get("format"))
    if name=="repeat":
        p=bind_args(args,kwargs,("source","repeat","separator"),required=2)
        value,separator=checked_string(p["source"]),checked_string(p.get("separator",""))
        count=p["repeat"]
        if type(count) is not int or count<0:
            raise ValueError("str.repeat requires a nonnegative integer repeat")
        if count==0:
            return ""
        if count*len(value)+(count-1)*len(separator)>MAX_STRING:
            raise ValueError("repeat output exceeds limit")
        if count==1 or not (value or separator):
            return value
        return value+(separator+value)*(count-1)
    if name=="replace":
        p=bind_args(args,kwargs,("source","target","replacement","occurrence"),required=3)
        source,target,replacement=(checked_string(p[key])
                                   for key in ("source","target","replacement"))
        n=p.get("occurrence",0)
        if type(n) is not int or n<0:
            raise ValueError("str.replace requires a nonnegative integer occurrence")
        # The source is already bounded. A nonempty search can have no more
        # than len(source)//len(target) distinct non-overlapping matches.
        if not target:
            if n>len(source):
                return source
            start=n
        else:
            if n>=len(source)//len(target):
                return source
            start=-len(target)
            for _ in range(n+1):
                start=source.find(target,start+len(target))
                if start<0:
                    return source
        if len(source)+len(replacement)-len(target)>MAX_STRING:
            raise ValueError("replace output exceeds limit")
        return source[:start]+replacement+source[start+len(target):]
    params={"tonumber":("string",),"split":("string","separator"),
            "replace_all":("source","target","replacement"),"trim":("source",),
            "contains":("source","str"),"length":("string",),"startswith":("source","str"),
            "endswith":("source","str"),"lower":("source",),"upper":("source",),
            "substring":("source","begin_pos","end_pos"),"pos":("source","str")}[name]
    p=bind_args(args,kwargs,params,required=len(params)-(name=="substring"))
    a=checked_string(p[params[0]])
    if name=="tonumber":
        if NUMERIC.fullmatch(a) is None:
            return None
        result=float(a)
        return result if math.isfinite(result) else None
    if name=="trim":
        return a.strip()
    if name=="length":
        return len(a)
    if name=="lower":
        return a.lower()
    if name=="upper":
        return a.upper()
    if name=="substring":
        i,j=p["begin_pos"],p.get("end_pos",len(a))
        if type(i) is not int or type(j) is not int or not 0<=i<=j<=len(a):
            raise ValueError("invalid substring indices")
        return a[i:j]
    b=checked_string(p[params[1]])
    if name=="contains":
        return b in a
    if name=="startswith":
        return a.startswith(b)
    if name=="endswith":
        return a.endswith(b)
    if name=="pos":
        offset=a.find(b)
        return offset if offset>=0 else None
    if name=="split":
        return PineArray("string",a.split(b) if b else list(a))
    if name=="replace_all":
        c=checked_string(p["replacement"])
        matches=a.count(b) if b else len(a)+1
        if len(a)+matches*(len(c)-len(b))>MAX_STRING:
            raise ValueError("replace output exceeds limit")
        return a.replace(b,c)
    raise ValueError("unknown string call")


def timeframe_seconds(value):
    value=checked_string(value)
    if re.fullmatch(r"[1-9][0-9]{0,3}",value):
        n=int(value)
        if n<=1440:
            return 60*n
    m=re.fullmatch(r"([1-9][0-9]{0,2})?([SDW])",value)
    if m:
        n=int(m[1] or "1")
        if m[2]=="S" and n in {1,5,10,15,30,45}:
            return n
        if m[2]=="D" and n<=365:
            return 86400*n
        if m[2]=="W" and n<=52:
            return 604800*n
    raise ValueError("unsupported timeframe spelling or calendar interval")


def valid_session(value):
    value=checked_string(value)
    if value=="24x7":
        return value
    if SESSION.fullmatch(value) is None:
        raise ValueError("invalid session")
    spans,_,days=value.partition(":")
    if len(set(days))!=len(days):
        raise ValueError("duplicate session day")
    for t in re.findall(r"[0-9]{4}",spans):
        if int(t[:2])>=24 or int(t[2:])>=60:
            raise ValueError("invalid session clock")
    return value


def call_input(kind,args,kwargs,override):
    names=("defval","title")
    if kind in {"int","float"} and "options" not in kwargs:
        names+=("minval","maxval","step","tooltip","inline","group","confirm")
    else:
        names+=("tooltip","inline","group","confirm")
    p=bind_args(args,kwargs,names, required=1,extras=("options","display","active","confirm"))
    for key in ("title","tooltip","inline","group"):
        if key in p:
            checked_string(p[key])
    for key in ("confirm","active"):
        if key in p and type(p[key]) is not bool:
            raise ValueError(f"input {key} requires bool")
    options=p.get("options")
    if options is not None and (not isinstance(options,tuple) or not options
            or any(k in p for k in ("minval","maxval","step"))):
        raise ValueError("input options must be a nonempty tuple exclusive of numeric bounds")
    def validate(v):
        if kind in {"int","time"}:
            if type(v) is not int or not _numeric(v):
                raise ValueError(f"input.{kind} requires an integer")
        elif kind=="float":
            if not _numeric(v):
                raise ValueError("input.float requires a finite number")
            v=float(v)
        elif kind=="bool":
            if type(v) is not bool:
                raise ValueError("input.bool requires bool")
        elif kind=="color":
            if not isinstance(v,PineColor):
                raise ValueError("input.color requires color")
        elif kind=="session":
            valid_session(v)
        elif kind=="timeframe":
            if checked_string(v) != "":
                # Inputs preserve TradingView strings such as M; the fixed feed
                # conversion rejects calendar timeframes at execution.
                if re.fullmatch(r"(?:[1-9][0-9]{0,3})?(?:[SDWM])|[1-9][0-9]{0,3}",v) is None:
                    raise ValueError("invalid input timeframe")
        else:
            checked_string(v)
        return v
    value=validate(p["defval"])
    if options is not None:
        options=tuple(map(validate,options))
    lo=validate(p["minval"]) if "minval" in p else None
    hi=validate(p["maxval"]) if "maxval" in p else None
    step=validate(p["step"]) if "step" in p else None
    if any(k in p for k in ("minval","maxval","step")) and kind not in {"int","float"}:
        raise ValueError("bounds only supported for numeric inputs")
    if lo is not None and hi is not None and lo>hi or step is not None and step<=0:
        raise ValueError("invalid input bounds or step")
    chosen=value if override is MISSING else validate(override)
    for v in (value,chosen):
        if options is not None and v not in options or lo is not None and v<lo or hi is not None and v>hi:
            raise ValueError("input outside declared bounds/options")
    return chosen


MISSING=object()


def parse_timestamp(value):
    text=checked_string(value)
    calendar=re.fullmatch(
        r"([0-9]{1,2}) ([A-Za-z]{3}) ([0-9]{4})"
        r"(?: ([0-9]{2}):([0-9]{2})(?::([0-9]{2}))?)?"
        r"(?: ([^ ]+))?",text)
    if calendar:
        day,mon,year,hour,minute,second,zone=calendar.groups()
        months="Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec".split()
        if mon not in months:
            raise ValueError("invalid timestamp month")
        if zone and re.fullmatch(r"[+-][0-9]{4}",zone):
            zone="UTC"+zone
        wall=datetime(int(year),months.index(mon)+1,int(day),
                      int(hour or 0),int(minute or 0),int(second or 0))
        return unambiguous_local_ms(wall,time_zone(zone or "UTC"))
    value=datetime.fromisoformat(text)
    return epoch_ms(value if value.tzinfo is not None else value.replace(tzinfo=timezone.utc))


def call_timestamp(args,kwargs,exchange_zone=None):
    if "dateString" in kwargs or len(args)==1 and not kwargs and type(args[0]) is str:
        p=bind_args(args,kwargs,("dateString",),required=1)
        return parse_timestamp(p["dateString"])
    if args and type(args[0]) is str:
        if "timezone" in kwargs:
            raise ValueError("duplicate timestamp timezone")
        kwargs=dict(kwargs,timezone=args[0])
        args=args[1:]
    p=bind_args(args,kwargs,("year","month","day","hour","minute","second"),
                required=3,extras=("timezone",))
    year,month,day,hour,minute,second=(p.get(name,0) for name in
                                    ("year","month","day","hour","minute","second"))
    if any(type(value) is not int for value in (year,month,day,hour,minute,second)):
        raise ValueError("timestamp calendar fields require integers")
    zone=p.get("timezone",exchange_zone)
    if zone is None:
        raise ValueError("timestamp calendar fields require an explicit or exchange timezone")
    # Normalize calendar overflow in wall time, before looking up the UTC
    # offset. This handles day zero and crossed month/year boundaries.
    years,m0=divmod(month-1,12)
    base=datetime(year+years,m0+1,1)
    wall=base+timedelta(days=day-1,hours=hour,minutes=minute,seconds=second)
    return unambiguous_local_ms(wall,time_zone(checked_string(zone)))
