#!/usr/bin/env python3
"""Builds Daijin/Resources/Places/towns.tsv: the towns a visit can be in.

    curl -O https://download.geonames.org/export/dump/cities500.zip && unzip cities500.zip
    python3 -I tools/towns/build.py cities500.txt

GeoNames, CC BY 4.0 (geonames.org). One line per town: name, country, latitude,
longitude, how many kilometres around it still count as it. The app looks a
visit's town up in this file, on the iPhone: nobody is asked where the user was.
"""
import math, pathlib, sys

OUT = pathlib.Path(__file__).resolve().parents[2] / "Daijin/Resources/Places/towns.tsv"

# What people call a place they go to, where that is wider than one town, or
# not what a map calls it. Name, country, latitude, longitude, kilometres.
REGIONS = [
    ("Goa", "IN", 15.40, 74.00, 52), ("Coorg", "IN", 12.42, 75.74, 32), ("Wayanad", "IN", 11.69, 76.13, 28),
    ("Spiti", "IN", 32.25, 78.03, 45), ("Bali", "ID", -8.45, 115.18, 75), ("Maldives", "MV", 3.20, 73.22, 450),
    ("Mauritius", "MU", -20.28, 57.55, 45), ("Lakshadweep", "IN", 10.57, 72.64, 200),
    ("Havelock", "IN", 12.00, 92.98, 14), ("Thekkady", "IN", 9.60, 77.16, 14), ("Vagamon", "IN", 9.69, 76.90, 10),
]
RENAMED = {
    ("Udagamandalam", "IN"): "Ooty", ("Puducherry", "IN"): "Pondicherry", ("Alappuzha", "IN"): "Alleppey",
    ("New York City", "US"): "New York", ("Bengaluru", "IN"): "Bengaluru", ("Port Blair", "IN"): "Port Blair",
    ("Sri Vijaya Puram", "IN"): "Port Blair", ("Cochin", "IN"): "Kochi", ("Darjiling", "IN"): "Darjeeling",
    ("Karaikkudi", "IN"): "Karaikudi", ("Lonavla", "IN"): "Lonavala", ("Ella Town", "LK"): "Ella", ("Ho Chi Minh City", "VN"): "Ho Chi Minh City",
}
# Small, and gone to on holiday.
SMALL = {"IN": """Munnar,Manali,Leh,Hampi,Gokarna,Varkala,Kodaikanal,Mahabalipuram,Mamallapuram,Lonavla,Khandala,Mahabaleshwar,Panchgani,Matheran,
Alibag,Mussoorie,Rishikesh,Nainital,Dharamsala,McLeod Ganj,Dalhousie,Kasol,Kasauli,Jaisalmer,Pushkar,Mount Abu,Udaipur,Khajuraho,Gulmarg,Pahalgam,
Sonamarg,Pelling,Lachung,Gangtok,Darjiling,Kalimpong,Kurseong,Cherrapunji,Tawang,Ziro,Yercaud,Coonoor,Kotagiri,Valparai,Thekkady,Kumily,
Vagamon,Kovalam,Rameswaram,Rameshwaram,Kanyakumari,Kanniyakumari,Chikmagalur,Chikkamagaluru,Sakleshpur,Badami,Dandeli,Agumbe,Karwar,Murudeshwar,
Araku,Lepakshi,Srisailam,Tirumala,Auroville,Tranquebar,Tharangambadi,Chettinad,Karaikudi,Karaikkudi,Orchha,Pachmarhi,Mandu,Ranthambore,Bundi,Mandawa,Diu,
Daman,Dwarka,Somnath,Puri,Konark,Udagamandalam,Shimla,Kufri,Auli,Joshimath,Badrinath,Lansdowne,Almora,Ranikhet,Kaza,Kargil,Bir""".replace("\n", ""),
    "TH": "Phuket,Krabi,Ko Samui,Pai,Ao Nang,Ban Ko Pha Ngan", "LK": "Ella Town,Mirissa,Galle,Sigiriya,Nuwara Eliya,Unawatuna,Bentota",
    "NP": "Pokhara,Lukla,Nagarkot", "BT": "Paro,Punakha,Thimphu", "VN": "Hoi An,Sa Pa,Da Lat", "ID": "Labuan Bajo,Ubud",
    "GR": "Fira,Mykonos,Oia", "CH": "Interlaken,Zermatt,Grindelwald,Luzern", "IT": "Positano,Amalfi,Cortina d'Ampezzo",
    "FR": "Chamonix-Mont-Blanc", "JP": "Hakone,Nikko,Nara-shi", "IS": "Reykjavík,Vík", "NZ": "Queenstown,Wanaka", "AT": "Hallstatt",
    "MY": "Kuah,Tanah Rata", "AE": "Ras Al Khaimah City", "GE": "Stepantsminda", "KH": "Siem Reap", "LA": "Luang Prabang"}
SMALL = {country: {name.strip() for name in names.split(",")} for country, names in SMALL.items()}


def far(a, b):
    p = math.pi / 180
    h = math.sin((b[0] - a[0]) * p / 2) ** 2 + math.cos(a[0] * p) * math.cos(b[0] * p) * math.sin((b[1] - a[1]) * p / 2) ** 2
    return 12742 * math.asin(min(1, math.sqrt(h)))


def reach(name, country, people):
    if (name, country) in (("Chennai", "IN"), ("Bengaluru", "IN")) or people >= 5_000_000:
        return 35
    return 25 if people >= 1_000_000 else 15 if people >= 300_000 else 10


rows = []
for line in open(sys.argv[1], encoding="utf-8"):
    f = line.rstrip("\n").split("\t")
    name, spot, code, country, people = f[1], (float(f[4]), float(f[5])), f[7], f[8], int(f[14] or 0)
    if code in ("PPLX", "PPLH", "PPLQ", "PPLW"):  # a part of a town, or one that is no more
        continue
    # Without the scholars' accents where the list is full of them: Kodaikānāl.
    if country in ("IN", "LK", "NP", "TH", "ID", "AE", "BT"):
        name = f[2]
    # GeoNames puts more people in these parts than in the city around them, which would take its name.
    if country == "IN" and name in ("Kanayannur", "Rasapudipalem"):  # Kochi, Visakhapatnam
        continue
    small = name in SMALL.get(country, ())
    if not (small or code == "PPLC" or people >= (40_000 if country == "IN" else 100_000)):
        continue
    rows.append((RENAMED.get((name, country), name), country, spot, reach(name, country, people), people, small))

# The larger one first; what lies well inside it is a part of it, unless people go there for itself.
rows.sort(key=lambda r: (-r[3], -r[4], r[0]))
kept = [(n, c, (lat, lng), km, True) for n, c, lat, lng, km in REGIONS]
cells = {}
def near(spot):
    for a in range(-1, 2):
        for b in range(-1, 2):
            yield from cells.get((math.floor(spot[0]) + a, math.floor(spot[1]) + b), ())
for name, country, spot, km, people, small in rows:
    if any(c == country and far(s, spot) <= k for n, c, s, k, _ in kept[: len(REGIONS)]):
        continue
    if any(far(s, spot) <= k * (0.35 if small else 0.9) for n, c, s, k, _ in near(spot)):
        continue
    if small:
        km = 12
    town = (name, country, spot, km, False)
    kept.append(town)
    cells.setdefault((math.floor(spot[0]), math.floor(spot[1])), []).append(town)

seen, lines = set(), []
for name, country, spot, km, _ in kept:
    if (name, country) in seen:  # the smaller of two alike in one country would take the other's name
        continue
    seen.add((name, country))
    lines.append(f"{name}\t{country}\t{spot[0]:.3f}\t{spot[1]:.3f}\t{km}")
OUT.write_text("\n".join(sorted(lines)) + "\n", encoding="utf-8")
print(len(lines), "towns,", OUT.stat().st_size, "bytes")
