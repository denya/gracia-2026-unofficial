#!/usr/bin/env python3
"""Build the 2026 agenda and its audit reports from reviewed factual observations."""

from __future__ import annotations

import csv
import hashlib
import json
import re
import unicodedata
from collections import Counter
from datetime import date, datetime, time, timedelta
from pathlib import Path
from zoneinfo import ZoneInfo

ROOT = Path(__file__).resolve().parent
GENERATED_AT = "2026-08-18T03:12:00+02:00"
DEFAULT_RETRIEVED_AT = "2026-08-18T00:51:26+02:00"
DAY_OF_CHECKED_AT = "2026-08-18T03:11:00+02:00"
TZ = ZoneInfo("Europe/Madrid")


def rights(basis: str, note: str, license_name: str | None = None) -> dict:
    return {"basis": basis, "license": license_name, "note": note}


def source(
    sid: str,
    publisher: str,
    kind: str,
    rank: int,
    url: str,
    locator: str,
    rights_value: dict,
    sha: str | None = None,
    etag: str | None = None,
    updated: str | None = None,
    retrieved: str = DEFAULT_RETRIEVED_AT,
) -> dict:
    return {
        "id": sid,
        "publisher": publisher,
        "kind": kind,
        "authorityRank": rank,
        "url": url,
        "retrievedAt": retrieved,
        "publishedAt": None,
        "updatedAt": updated,
        "locator": locator,
        "contentSha256": sha,
        "etag": etag,
        "rights": rights_value,
    }


FACTS_ONLY = rights("facts-only", "Factual fields and links only; no copied descriptions, layout, artwork, logos, or media.")
OSM_RIGHTS = rights("open-license", "Coordinate data requires OpenStreetMap contributor attribution.", "ODbL 1.0")

SOURCES = [
    source(
        "district-pdf-2026",
        "Districte de Gràcia",
        "official-pdf",
        3,
        "https://img.beteve.cat/wp-content/uploads/2026/08/Programa_de_la_Festa_Major_de_Gracia_2026-districte-2026-08-10.pdf",
        "52-page programme closed 2026-07-29; event page locators are in claim notes",
        FACTS_ONLY,
        "5fbf87290322a225e6ccd04cd9033ed56af5e1c9997c90bd5ec1008edfdf394d",
        "7fe1b0afe0fc147bf11d7d39bccabdbb",
        "2026-08-10T11:38:46+02:00",
        retrieved="2026-08-18T01:04:06+02:00",
    ),
    source(
        "beteve-guide",
        "betevé",
        "media",
        4,
        "https://beteve.cat/agenda/festes-gracia-programa/",
        "Current guide; corroboration and discovery only",
        FACTS_ONLY,
        "a5274a1e59d03abfcb2a9cfdf8d8b0e6a9d4f867b0be41ca21b6736ceda954bc",
        retrieved=DAY_OF_CHECKED_AT,
    ),
    source(
        "heliogabal-festigabal",
        "Heliogàbal",
        "organizer-web",
        2,
        "https://www.heliogabal.com/",
        "Homepage programme entries for 15 and 16 August 2026 at Jardins de la Sedeta",
        FACTS_ONLY,
        "9552478f0de3430c0a3255ec9761737e4085069c51b2056a096174c1548bccc2",
        retrieved="2026-08-18T01:07:40+02:00",
    ),
    source(
        "los40-roundup",
        "LOS40 Barcelona",
        "media",
        4,
        "https://los40.com/2026/08/14/festa-major-de-gracia-2026-fechas-y-conciertos-gratuitos-en-barcelona/",
        "Plaça del Folk list; retained only as rejected conflict evidence",
        FACTS_ONLY,
    ),
    source(
        "sorollada-listing",
        "AgendaConcerts.cat",
        "specialist-listing",
        4,
        "https://agendaconcerts.cat/es/concert/12849/roko-banana-sotabosc-obaga-boveda-del-sol-pla-a-del-raspall-barcelona",
        "VIII Sorollada date, time, venue, lineup, and organizer-post link",
        FACTS_ONLY,
    ),
    source(
        "sorollada-instagram",
        "VIII Sorollada public organizer post",
        "commission-social",
        1,
        "https://www.instagram.com/p/Da-47Z0thVO/",
        "Public post metadata: 18 August edition and Roko Banana, Sotabosc, Obaga, Bóveda del Sol lineup; no time or venue",
        rights("facts-only", "Manual review only; no scraping, caption reuse, artwork, or access-control bypass."),
        "df008e0d63dd24a0f133b4573e5253f630d75c7b6cebe8ef7c1e955de3c64d88",
        retrieved=DAY_OF_CHECKED_AT,
    ),
    source(
        "fundacio-agenda-2026",
        "Fundació Festa Major de Gràcia",
        "official-web",
        2,
        "https://festamajordegracia.cat/agenda/",
        "August 2026 public calendar returned Sense esdeveniments for 18 August; absence is not cancellation evidence",
        FACTS_ONLY,
        "71e2b372f411208f41e4b16354de99502657ece27dc1c99a65c0b3acab22375b",
        retrieved=DAY_OF_CHECKED_AT,
    ),
    source(
        "llibertat-commission-page",
        "Comissió del Carrer de la Llibertat - Fundació Festa Major de Gràcia",
        "organizer-web",
        2,
        "https://festamajordegracia.cat/comission/llibertat/",
        "Current 2026 commission/theme page; no event timetable or accessible-visit change notice exposed",
        FACTS_ONLY,
        "857ed655a5ec706b28e4b0a4ce8e366429847998941eec881f20c0716331c540",
        retrieved=DAY_OF_CHECKED_AT,
    ),
    source(
        "gegants-passejada",
        "Gegants de Gràcia",
        "organizer-web",
        2,
        "https://gegantsdegracia.cat/festa-major-de-gracia/passejada-dels-gegantons-pels-carrers-guarnits/",
        "Organizer tradition page says the annual route varies and is published in the official programme; no 2026 day-of change notice",
        FACTS_ONLY,
        "df6779303cee65ff38d9e84d9b14c5933cc32d65a185a831d4ad315b76bd3468",
        retrieved=DAY_OF_CHECKED_AT,
    ),
    source(
        "cvg-home-2026",
        "Castellers de la Vila de Gràcia",
        "organizer-web",
        2,
        "https://cvg.cat/",
        "Organizer homepage reviewed for the 18 August plaça rehearsal; no event-grain listing or day-of change notice exposed",
        FACTS_ONLY,
        "68acd6a1f4988ccccd1b5a9dfe326d539d5d23d86854613591217550fdf0bca3",
        retrieved=DAY_OF_CHECKED_AT,
    ),
    source(
        "radio-gracia-festa-major",
        "Ràdio Gràcia",
        "organizer-web",
        2,
        "https://radiogracia.net/artist/festa-major-de-gracia/",
        "Official Festa Major programme archive reviewed; no 2026 Rovira event-grain page or day-of change notice exposed",
        FACTS_ONLY,
        "4d855c86853eb9cfa364075dd8c9798b4e648799b10cc5e24940d0b11f78c80f",
        retrieved=DAY_OF_CHECKED_AT,
    ),
    source(
        "biblioteca-narracio-2026",
        "Biblioteca Virtual - Diputació de Barcelona",
        "venue-web",
        2,
        "https://bibliotecavirtual.diba.cat/ca/detall-esdeveniment/-/contingut/347228/festa-major-de-gr%C3%A0cia-2026-1",
        "Event detail: Narració per correspondència, 18 August 2026 at 11:30, one-hour duration, Biblioteca Vila de Gràcia",
        FACTS_ONLY,
        "d685f77fe59a444a2af033d7dfbb25120890572a2c155f21ae000961d9431fc1",
        retrieved=DAY_OF_CHECKED_AT,
    ),
    source(
        "biblioteca-vila-status",
        "Biblioteca Virtual - Diputació de Barcelona",
        "venue-web",
        2,
        "https://bibliotecavirtual.diba.cat/ca/barcelona-gracia-biblioteca-vila-de-gracia-rosa-m-arquimbau",
        "Venue page lists the event and warns generally that opening may be affected by an indefinite strike; it does not cancel this event",
        FACTS_ONLY,
        "f91909f5d9fbf67ceac7256b77b791fdb811073d9cc2da703b42577f559b8da4",
        retrieved=DAY_OF_CHECKED_AT,
    ),
    source(
        "existing-map-places",
        "Gràcia 2026 Unofficial map dataset",
        "map-data",
        2,
        "https://github.com/denya/gracia-2026-unofficial/blob/719484389d5d530ea346d7cf79b71dd2cfdf77c5/GraciaMap/Resources/FestivalData.json",
        "Pinned existing-map OSM geometry: labelCoordinate generally; Sant Roc uses Llibertat path[0] at the capelleta intersection",
        OSM_RIGHTS,
        "944e28729a9846cfa39f9175114f2fbdf62c876ae5fc45897ef154b649027a86",
        retrieved="2026-08-18T01:03:00+02:00",
    ),
]

CAT_IDS = {15: 2086, 16: 2087, 17: 2089, 18: 2090, 19: 2091, 20: 2092, 21: 2093}
CAT_HASHES = {
    16: "fea7326450e02928eb67a5d7511c106e4761d7a461a86f6f973ee5c406cfbd68",
    17: "ea9fe43bea89305c59574dbc1175866e731bb72a006fc2afc0490b40e83dfa80",
    18: "6367df5aa79aae4629717cec1de81668d1fb85e3081a0a825a8dd1a801e3fca0",
}
CAT_RETRIEVED = {16: "2026-08-18T01:06:39+02:00", 17: "2026-08-18T01:06:40+02:00", 18: DAY_OF_CHECKED_AT}
for day, page_id in CAT_IDS.items():
    SOURCES.append(
        source(
            f"cat-folk-{day}",
            "Centre Artesà Tradicionàrius",
            "organizer-web",
            2,
            f"https://www.tradicionarius.cat/ca/la-placa-del-folk-2026---22_-edicio---{day}-d_agost/programacio/{page_id}",
            f"Plaça del Folk programme for {day} August 2026",
            FACTS_ONLY,
            CAT_HASHES.get(day),
            retrieved=CAT_RETRIEVED.get(day, "2026-08-18T01:12:00+02:00"),
        )
    )


def osm_source(sid: str, osm_type: str, osm_id: int, locator: str) -> str:
    SOURCES.append(
        source(
            sid,
            "OpenStreetMap contributors",
            "map-data",
            2,
            f"https://www.openstreetmap.org/{osm_type}/{osm_id}",
            locator,
            OSM_RIGHTS,
            retrieved="2026-08-18T01:05:00+02:00",
        )
    )
    return sid


OSM = {
    "dones36": osm_source("osm-dones36", "way", 323277629, "Way 323277629 centroid"),
    "sol": osm_source("osm-sol", "way", 1330931571, "Way 1330931571 centroid"),
    "virreina": osm_source("osm-virreina", "way", 9984160, "Way 9984160 centroid"),
    "biblioteca": osm_source("osm-biblioteca-vila", "way", 254689522, "Way 254689522 centroid"),
    "ateneu": osm_source("osm-ateneu-fabricacio", "way", 643540797, "Way 643540797 centroid"),
    "musons": osm_source("osm-musons", "node", 11819963090, "Node 11819963090"),
    "parroquia": osm_source("osm-parroquia-santa-maria", "way", 1548129575, "Way 1548129575 centroid"),
    "salmeron": osm_source("osm-pla-salmeron", "way", 132555249, "Way 132555249 centroid"),
    "oratori": osm_source("osm-oratori-sant-felip-neri", "way", 138311065, "Way 138311065 centroid"),
    "revolucio": osm_source("osm-revolucio", "way", 10069474, "Way 10069474 centroid"),
    "joanic": osm_source("osm-joanic", "way", 24040936, "Way 24040936 centroid"),
    "sedeta": osm_source("osm-sedeta", "way", 678009186, "Way 678009186 centroid"),
    "gran69": osm_source("osm-gran-gracia-69", "node", 6167869655, "Node 6167869655"),
    "diamant": osm_source("osm-diamant", "way", 9984157, "Way 9984157 centroid"),
    "jardinets": osm_source("osm-jardinets", "way", 237652087, "Way 237652087 centroid"),
    "pimargall": osm_source("osm-pi-margall-escorial", "node", 3311911807, "Node 3311911807"),
    "raspall": osm_source("osm-raspall", "way", 870568159, "Way 870568159 centroid"),
}


def venue(
    vid: str,
    name: str,
    kind: str,
    lat: float,
    lon: float,
    source_id: str,
    address: str | None = None,
    place_id: str | None = None,
) -> dict:
    return {
        "id": vid,
        "name": name,
        "kind": kind,
        "streetAddress": address,
        "placeId": place_id,
        "coordinate": {"latitude": lat, "longitude": lon, "sourceId": source_id},
    }


VENUES = {
    "vila": venue("placa-vila", "Plaça de la Vila de Gràcia", "square", 41.4001831, 2.1576521, "existing-map-places", "Plaça de la Vila de Gràcia, Barcelona", "placa-vila"),
    "districte": venue("seu-districte-gracia", "Seu del Districte de Gràcia", "building", 41.4002243, 2.1575761, "district-pdf-2026", "Plaça de la Vila de Gràcia, 2, Barcelona"),
    "lluis-vives": venue("carrer-lluis-vives", "Carrer de Lluís Vives", "street", 41.4000876, 2.1628149, "existing-map-places", "Carrer de Lluís Vives, Barcelona", "lluis-vives"),
    "poble-gitano": venue("placa-poble-gitano", "Plaça del Poble Gitano", "square", 41.4018332, 2.1606165, "existing-map-places", "Plaça del Poble Gitano, Barcelona", "poble-gitano"),
    "travessia": venue("travessia-sant-antoni", "Travessia de Sant Antoni", "street", 41.4024816, 2.1542899, "existing-map-places", "Travessia de Sant Antoni, Barcelona", "travessia-sant-antoni"),
    "rovira": venue("placa-rovira-trias", "Plaça de Rovira i Trias", "square", 41.4076361, 2.1585094, "existing-map-places", "Plaça de Rovira i Trias, Barcelona", "rovira-trias"),
    "tordera": venue("carrer-tordera", "Carrer de Tordera", "street", 41.4004202, 2.1599663, "existing-map-places", "Carrer de Tordera, Barcelona", "tordera"),
    "verdi": venue("carrer-verdi", "Carrer de Verdi", "street", 41.4046935, 2.1559427, "existing-map-places", "Carrer de Verdi, Barcelona", "verdi"),
    "mozart": venue("carrer-mozart", "Carrer de Mozart", "street", 41.3996442, 2.1579236, "existing-map-places", "Carrer de Mozart, Barcelona", "mozart"),
    "providencia": venue("carrer-providencia", "Carrer de la Providència", "street", 41.4067466, 2.1571146, "existing-map-places", "Carrer de la Providència, Barcelona", "providencia"),
    "llibertat": venue("carrer-llibertat", "Carrer de la Llibertat", "street", 41.3995215, 2.1609868, "existing-map-places", "Carrer de la Llibertat, Barcelona", "llibertat"),
    "dones36": venue("placa-dones-36", "Plaça de les Dones del 36", "square", 41.4045150, 2.1536429, OSM["dones36"], "Plaça de les Dones del 36, Barcelona"),
    "sol": venue("placa-sol", "Plaça del Sol", "square", 41.4016246, 2.1567108, OSM["sol"], "Plaça del Sol, Barcelona"),
    "carrer-sol": venue("carrer-sol", "Carrer del Sol", "street", 41.4021240, 2.1553687, "district-pdf-2026", "Carrer del Sol, Barcelona"),
    "virreina": venue("placa-virreina", "Plaça de la Virreina", "square", 41.4049466, 2.1572278, OSM["virreina"], "Plaça de la Virreina, Barcelona"),
    "biblioteca": venue("biblioteca-vila-gracia", "Biblioteca Vila de Gràcia Rosa M. Arquimbau", "building", 41.4015563, 2.1583453, OSM["biblioteca"], "Torrent de l'Olla, 104, Barcelona"),
    "ateneu": venue("ateneu-fabricacio-gracia", "Ateneu de Fabricació de Gràcia", "building", 41.3990963, 2.1613397, OSM["ateneu"], "Carrer del Perill, 8, Barcelona"),
    "musons": venue("espai-albert-musons", "Espai Cultural Albert Musons", "building", 41.4060126, 2.1565713, OSM["musons"], "Carrer de l'Alzina, 9, Barcelona"),
    "parroquia": venue("parroquia-santa-maria-gracia", "Parròquia de Santa Maria de Gràcia", "building", 41.3984826, 2.1577747, OSM["parroquia"], "Carrer de Gràcia, 3, Barcelona"),
    "salmeron": venue("pla-salmeron", "Pla de Salmerón", "route", 41.3982329, 2.1572352, OSM["salmeron"], "Pla de Salmerón, Barcelona"),
    "sant-roc": venue("capelleta-sant-roc", "Capelleta de Sant Roc", "building", 41.3998531, 2.1614256, "existing-map-places", "Carrer de la Llibertat amb Fraternitat, Barcelona", "llibertat"),
    "oratori": venue("oratori-sant-felip-neri", "Oratori de Sant Felip Neri", "building", 41.4021240, 2.1553687, OSM["oratori"], "Carrer del Sol, Barcelona"),
    "revolucio": venue("placa-revolucio", "Plaça de la Revolució", "square", 41.4026635, 2.1581461, OSM["revolucio"], "Plaça de la Revolució, Barcelona"),
    "joanic": venue("placa-joanic", "Plaça d'en Joanic", "square", 41.4054141, 2.1625567, OSM["joanic"], "Plaça d'en Joanic, Barcelona"),
    "sedeta": venue("jardins-sedeta", "Jardins de la Sedeta", "park", 41.4054893, 2.1675677, OSM["sedeta"], "Jardins de la Sedeta, Barcelona"),
    "gran69": venue("gran-gracia-69", "Carrer Gran de Gràcia, 69", "street", 41.3999390, 2.1552194, OSM["gran69"], "Carrer Gran de Gràcia, 69, Barcelona"),
    "diamant": venue("placa-diamant", "Plaça del Diamant", "square", 41.4040616, 2.1558549, OSM["diamant"], "Plaça del Diamant, Barcelona"),
    "jardinets": venue("jardinets-gracia", "Jardinets de Gràcia", "park", 41.3971448, 2.1585862, OSM["jardinets"], "Jardinets de Gràcia, Barcelona"),
    "pi-margall": venue("pi-margall-escorial", "Pi i Margall amb Escorial", "street", 41.4059716, 2.1627997, OSM["pimargall"], "Carrer de Pi i Margall amb Escorial, Barcelona"),
    "raspall": venue("placa-raspall", "Plaça del Raspall", "square", 41.4012383, 2.1608128, OSM["raspall"], "Plaça del Raspall, Barcelona"),
    "esglesia": venue("carrer-esglesia", "Carrer de l'Església", "street", 41.4053889, 2.1570111, "district-pdf-2026", "Carrer de l'Església, Barcelona"),
    "gran-agata": venue("gran-gracia-agata-badia", "Gran de Gràcia amb Àgata Badia", "route", 41.4081900, 2.1532100, "district-pdf-2026", "Gran de Gràcia amb Àgata Badia, Barcelona"),
    "passeig-sant-joan": venue("passeig-sant-joan", "Passeig de Sant Joan", "route", 41.4045500, 2.1649000, "district-pdf-2026", "Passeig de Sant Joan, Barcelona"),
}


def slug(value: str) -> str:
    value = unicodedata.normalize("NFKD", value).encode("ascii", "ignore").decode().lower()
    return re.sub(r"[^a-z0-9]+", "-", value).strip("-")


def local(day: str, hm: str) -> datetime:
    return datetime.combine(date.fromisoformat(day), time.fromisoformat(hm), TZ)


EVENTS: list[dict] = []
ID_COUNTS: Counter[str] = Counter()


def add_event(
    day: str,
    hm: str,
    title: str,
    venue_key: str,
    event_type: str,
    page: str,
    *,
    end: str | None = None,
    end_day: str | None = None,
    tags: tuple[str, ...] = (),
    performers: tuple[str, ...] = (),
    primary: str = "district-pdf-2026",
    primary_observed: dict | None = None,
    corroborating: tuple[str | tuple[str, dict], ...] = (),
    rejected: tuple[tuple[str, str | None, str | None, str | None, str], ...] = (),
    verification: str | None = None,
    verification_note: str | None = None,
    summary: str | None = None,
) -> dict:
    start_dt = local(day, hm)
    end_dt = local(end_day or day, end) if end else None
    venue_value = VENUES[venue_key]
    base = f"fmg26-{start_dt:%Y%m%d}-{start_dt:%H%M}-{slug(venue_value['id'])}-{slug(title)[:42].rstrip('-')}"
    ID_COUNTS[base] += 1
    event_id = base if ID_COUNTS[base] == 1 else f"{base}-{ID_COUNTS[base]}"
    canonical_observed = {
        "title": title,
        "start": start_dt.isoformat(),
        "end": end_dt.isoformat() if end_dt else None,
        "venueName": venue_value["name"],
        "status": "scheduled",
    }
    claim = {
        "sourceId": primary,
        "outcome": "accepted",
        "observed": {**canonical_observed, **(primary_observed or {})},
        "note": page,
    }
    claims = [claim]
    corroborating_ids = []
    for item in corroborating:
        sid, observed = item if isinstance(item, tuple) else (item, {})
        corroborating_ids.append(sid)
        claims.append({"sourceId": sid, "outcome": "corroborating", "observed": {**canonical_observed, **observed}, "note": f"{page}; independent source agrees."})
    for sid, rejected_start, rejected_end, rejected_venue, note in rejected:
        claims.append(
            {
                "sourceId": sid,
                "outcome": "rejected",
                "observed": {
                    "title": title,
                    "start": rejected_start,
                    "end": rejected_end,
                    "venueName": rejected_venue,
                    "status": "scheduled",
                },
                "note": note,
            }
        )
    source_ids = list(dict.fromkeys([primary, *corroborating_ids, *(r[0] for r in rejected)]))
    primary_source = next(item for item in SOURCES if item["id"] == primary)
    primary_rank = primary_source["authorityRank"]
    if verification is None:
        verification = "verified" if primary_rank <= 2 else "provisional"
    if verification_note is None:
        verification_note = (
            "Accepted from a rank-1/2 event source; no newer controlling change was observed at the snapshot."
            if verification == "verified"
            else "Accepted from the rank-3 official District programme; provisional until a rank-1/2 event or controlling day-of source confirms it."
        )
    event = {
        "id": event_id,
        "revision": 1,
        "title": title,
        "summaryOriginal": summary or f"{title} at {venue_value['name']}.",
        "schedule": {
            "start": start_dt.isoformat(),
            "end": end_dt.isoformat() if end_dt else None,
            "endStatus": "source-provided" if end_dt else "unknown",
            "timezone": "Europe/Madrid",
        },
        "venue": venue_value,
        "type": event_type,
        "tags": list(tags),
        "performers": list(performers),
        "sourceIds": source_ids,
        "claims": claims,
        "status": "scheduled",
        "statusNote": None,
        "supersedesEventId": None,
        "verification": {"status": verification, "lastVerifiedAt": primary_source["retrievedAt"], "note": verification_note},
    }
    EVENTS.append(event)
    return event


def batch(day: str, venue_key: str, page: str, rows: list[tuple], **defaults) -> None:
    for row in rows:
        hm, title, event_type, *rest = row
        options = dict(defaults)
        if rest and rest[0]:
            options.update(rest[0])
        add_event(day, hm, title, venue_key, event_type, page, **options)


# Ràdio Gràcia: District programme p.5.
batch("2026-08-14", "vila", "District PDF p.5: Ràdio Gràcia", [("18:00", "Ràdio Gràcia: cobertura especial del pregó", "other")])
batch("2026-08-15", "lluis-vives", "District PDF p.5: Ràdio Gràcia", [("17:30", "Ràdio Gràcia: tertúlia de carrers", "other", {"end": "19:30", "performers": ("Los Buenos Valedores",)})])
batch("2026-08-16", "poble-gitano", "District PDF p.5: Ràdio Gràcia", [("12:00", "Ràdio Gràcia: tertúlia de carrers", "other", {"end": "14:00", "performers": ("Yumitus del Pichón", "Peret Reyes", "Ezequiel")})])
batch("2026-08-17", "travessia", "District PDF p.5: Ràdio Gràcia", [("12:00", "Ràdio Gràcia: tertúlia de carrers", "other", {"end": "14:00", "performers": ("La Tour de Carol",)})])
batch("2026-08-17", "vila", "District PDF p.5: Ràdio Gràcia", [("20:30", "Ràdio Gràcia: especial Terços amunt", "culture")])
batch("2026-08-18", "rovira", "District PDF p.5: Ràdio Gràcia", [("12:00", "Ràdio Gràcia: tertúlia de carrers", "other", {"end": "14:00", "performers": ("Eteria",)})])
batch("2026-08-19", "tordera", "District PDF p.5: Ràdio Gràcia", [("12:00", "Ràdio Gràcia: tertúlia de carrers", "other", {"end": "14:00", "performers": ("Los Manolos", "Martí Sanante", "Laie")})])
batch("2026-08-19", "vila", "District PDF p.5: Ràdio Gràcia", [("18:00", "Ràdio Gràcia: cobertura dels premis als carrers guarnits", "other")])
batch("2026-08-20", "verdi", "District PDF p.5: Ràdio Gràcia", [("12:00", "Ràdio Gràcia: tertúlia de cinema", "culture", {"end": "14:00"})])
batch("2026-08-21", "mozart", "District PDF p.5: Ràdio Gràcia", [("12:00", "Ràdio Gràcia: tertúlia de literatura", "culture", {"end": "14:00"})])

# Culture-popular programme: District PDF pp.9-15.
batch("2026-08-14", "esglesia", "District PDF p.9", [("17:00", "Plantada de colles", "parade")])
batch("2026-08-14", "musons", "District PDF p.9", [("17:30", "La passada del pregó", "parade")])
batch("2026-08-14", "vila", "District PDF p.9", [
    ("18:30", "Tabals i gralles d'inici de Festa", "music"),
    ("18:50", "Ball de l'Àliga", "culture"),
    ("19:00", "Pregó oficial de la Festa Major de Gràcia", "culture", {"performers": ("Vicenç Sanclemente García",)}),
    ("20:00", "Assaig dels Castellers de la Vila de Gràcia", "culture"),
])
batch("2026-08-15", "districte", "District PDF p.10", [("08:00", "Coets d'inici de Festa Major", "culture")])
batch("2026-08-15", "vila", "District PDF p.10", [
    ("08:00", "Matinades de gralles i tabalers", "parade"),
    ("10:00", "Seguici institucional cap a l'ofici", "parade"),
])
batch("2026-08-15", "revolucio", "District PDF p.10", [("08:30", "Matinades de Foc", "parade")])
batch("2026-08-15", "parroquia", "District PDF p.10", [
    ("10:30", "Missa de Festa Major", "culture"),
    ("11:45", "Lluïments a la sortida de l'ofici", "culture"),
])
batch("2026-08-15", "salmeron", "District PDF p.10", [("12:00", "Plantada de colles de foc", "parade")])
batch("2026-08-15", "vila", "District PDF p.11", [
    ("12:15", "Matí de Festa Major", "parade"),
    ("13:30", "Timbgrallers, foto de família i fi del matí", "culture"),
])
batch("2026-08-15", "gran-agata", "District PDF p.11", [
    ("18:00", "Plantada de cultura popular", "parade"),
    ("18:30", "XXVII Cercavila de cultura popular", "parade"),
])
batch("2026-08-16", "vila", "District PDF p.12", [
    ("10:30", "Cercavila de Sant Roc", "parade"),
    ("12:00", "Diada Castellera de Festa Major", "culture", {"performers": ("Xiquets de Reus", "Castellers de la Vila de Gràcia")}),
    ("17:00", "Convidada dels Gegants de Gràcia", "parade"),
    ("20:00", "Versots de les colles de foc de Gràcia", "culture"),
])
batch("2026-08-16", "sant-roc", "District PDF p.12", [("11:00", "Homenatge a Sant Roc", "culture")])
batch("2026-08-16", "virreina", "District PDF p.12", [("19:00", "Tabalada de versots", "parade")])
batch("2026-08-18", "carrer-sol", "District PDF p.13", [
    ("10:00", "Passejada de gegantons pels carrers guarnits", "parade"),
    ("10:30", "Cercavila de gegantons", "parade"),
])
batch("2026-08-18", "vila", "District PDF p.13", [("20:00", "Assaig dels Castellers de la Vila de Gràcia", "culture")])
batch("2026-08-19", "vila", "District PDF p.14", [
    ("18:00", "Lliurament de premis del concurs de carrers guarnits", "culture"),
    ("20:30", "Diada castellera de Completes – Mike Lane", "culture"),
])
batch("2026-08-19", "sol", "District PDF p.14", [("20:00", "Baixada del Pilar caminat", "parade")])
batch("2026-08-21", "revolucio", "District PDF p.14", [
    ("17:30", "Toca dormir: plantada de gegants i gegantons", "parade"),
    ("18:30", "Toca dormir: cercavila", "parade"),
])
batch("2026-08-21", "salmeron", "District PDF pp.14-15", [("19:00", "Correfoc infantil", "parade")])
batch("2026-08-21", "vila", "District PDF p.15", [
    ("21:00", "Arribada del correfoc infantil i lluïments finals", "culture"),
    ("21:30", "Correfoc adult", "parade"),
    ("23:30", "Lluïments finals del correfoc", "culture"),
])

# Plaça de les Dones del 36: District PDF pp.17-21.
batch("2026-08-15", "dones36", "District PDF pp.17-18", [
    ("10:30", "Cursa de cavalls", "family", {"end": "13:30", "tags": ("sustainability",)}),
    ("10:30", "EcoJuga", "family", {"end": "13:30", "tags": ("sustainability",)}),
    ("10:30", "La teva rajola, el teu missatge sostenible", "workshop", {"end": "13:30", "tags": ("sustainability",)}),
    ("10:30", "Taller de bijuteria amb xicrandes", "workshop", {"end": "13:30"}),
    ("10:30", "Cosmètica natural", "workshop", {"end": "13:30", "tags": ("sustainability",)}),
    ("10:30", "Taller de titelles d'ocells", "workshop", {"end": "13:30", "tags": ("sustainability",)}),
    ("18:30", "Ikram Essaghir: música d'arrels i reivindicació", "music", {"performers": ("Ikram Essaghir",)}),
    ("20:30", "Nazareno Saavedra & Co.: percussió argentina", "music", {"performers": ("Nazareno Saavedra & Co.",)}),
    ("22:30", "Nit de ritmes cubans amb Telva Rojas", "music", {"performers": ("Telva Rojas",)}),
])
batch("2026-08-16", "dones36", "District PDF p.18", [
    ("10:00", "Escape room: La missió verda", "family", {"end": "14:00", "tags": ("sustainability",)}),
    ("17:30", "Recital dramatitzat amb Teresa Vergés", "culture", {"performers": ("Teresa Vergés",)}),
    ("19:00", "Concert d'ANK1ms", "music", {"performers": ("ANK1ms",)}),
    ("21:00", "Taller de Lindy Hop", "workshop", {"performers": ("Barcelona SwingCats",), "tags": ("dance",)}),
    ("22:30", "Concert de swing amb The A swing band", "music", {"performers": ("The A swing band",), "tags": ("swing",)}),
])
batch("2026-08-17", "dones36", "District PDF p.19", [
    ("11:00", "La princesa i el pastor", "family", {"performers": ("Blai Senabre",), "tags": ("accessible",)}),
    ("12:30", "Taller El Jardí de l'ànima", "workshop"),
    ("17:30", "Taller de tote bags", "workshop", {"performers": ("Persianes amb Ànima",)}),
    ("19:30", "Partida de TRIVIAL col·lectiva", "food-community", {"end": "21:30", "tags": ("community",)}),
    ("22:30", "Fem caliu! amb Edu Mutante", "culture", {"performers": ("Edu Mutante",), "tags": ("accessible", "comedy")}),
])
batch("2026-08-18", "dones36", "District PDF p.20", [
    ("10:00", "Tast d'instruments amb l'EMOG", "workshop", {"performers": ("EMOG",)}),
    ("11:30", "Els Bosca, a la vora de la mar", "family", {"tags": ("accessible",)}),
    ("19:30", "Concert amb Fora de Lloc", "music", {"performers": ("Fora de Lloc",)}),
    ("22:30", "Nit de rumba catalana amb Els Tets", "music", {"performers": ("Els Tets",), "tags": ("rumba",)}),
])
batch("2026-08-19", "dones36", "District PDF pp.20-21", [
    ("11:00", "Taller de pintura, art i creativitat en família", "workshop"),
    ("13:00", "UALA!!! amb Piccolo Cirkus", "family", {"performers": ("Piccolo Cirkus",), "tags": ("circus",)}),
    ("18:30", "Concert amb Todo sobre mi Gata", "music", {"performers": ("Todo sobre mi Gata",), "tags": ("accessible",)}),
    ("20:30", "Concert amb Halldor Mar Trio", "music", {"performers": ("Halldor Mar Trio",)}),
    ("22:30", "Concert de Tori Sparks", "music", {"performers": ("Tori Sparks",), "tags": ("accessible", "rock")}),
])
batch("2026-08-20", "dones36", "District PDF p.21", [
    ("11:00", "Juguem amb Mozart", "family"),
    ("13:00", "Celebration amb Montse Colomé", "culture", {"performers": ("Montse Colomé",), "tags": ("dance",)}),
    ("18:30", "Concert amb Family Fragance", "music", {"performers": ("Family Fragance",)}),
    ("20:30", "Concert amb Meritxell Gené", "music", {"performers": ("Meritxell Gené",)}),
    ("22:30", "Concert amb Big Mama Montse & Captain's Brotherhood", "music", {"performers": ("Big Mama Montse", "Captain's Brotherhood"), "tags": ("accessible", "blues")}),
])

# Plaça del Folk: CAT organizer pages are accepted; District PDF pp.22-25 corroborates.
FOLK = {
    15: [("22:00", "Concert amb La Cosina", "music", {"performers": ("La Cosina",)}), ("23:30", "Concert amb Germà Negre", "music", {"performers": ("Germà Negre",)})],
    16: [("11:00", "Contes que volten el món", "family", {"performers": ("Susagna Navó",), "tags": ("accessible",)}), ("17:30", "IX Combat de glosa de la Vila de Gràcia", "culture"), ("21:15", "Percussió amb Kabum", "music", {"performers": ("Kabum",)}), ("21:30", "Concert amb SOLC", "music", {"performers": ("SOLC",)}), ("23:15", "Percussió amb Kabum", "music", {"performers": ("Kabum",)}), ("23:30", "Concert amb Pepet i Marieta", "music", {"performers": ("Pepet i Marieta",)})],
    17: [("11:00", "Animació musical amb Jaume Barri", "family", {"performers": ("Jaume Barri",)}), ("19:00", "Taller de danses europees", "workshop", {"performers": ("Ilaria Poddine",), "tags": ("dance",)}), ("22:00", "Ball folk amb Liv Hallum", "music", {"performers": ("Liv Hallum",), "tags": ("folk", "dance")})],
    18: [("11:00", "Bon vent! amb Ebri Knight", "music", {"performers": ("Ebri Knight",), "tags": ("folk",)}), ("19:30", "Taller de rumba amb Derrumband", "workshop", {"performers": ("Derrumband",), "tags": ("rumba",)}), ("21:45", "Percussió amb Tabalers de la Diabòlica de Gràcia", "music", {"performers": ("Tabalers de la Diabòlica de Gràcia",)}), ("22:00", "Concert amb Derrumband", "music", {"performers": ("Derrumband",), "tags": ("rumba",)}), ("23:45", "Percussió amb Tabalers de la Diabòlica de Gràcia", "music", {"performers": ("Tabalers de la Diabòlica de Gràcia",)})],
    19: [("11:00", "Contes que fan la festa", "family", {"performers": ("Susagna Navó",), "tags": ("accessible",)}), ("21:15", "Percussió amb Kabum", "music", {"performers": ("Kabum",)}), ("21:30", "Concert amb Eskamot", "music", {"performers": ("Eskamot",), "tags": ("folk",)}), ("23:15", "Percussió amb Kabum", "music", {"performers": ("Kabum",)}), ("23:30", "Concert amb Trèvol", "music", {"performers": ("Trèvol",), "tags": ("folk",)})],
    20: [("11:00", "Animació musical amb Filomena", "family", {"performers": ("Filomena",)}), ("18:00", "Taller de música gallega", "workshop", {"performers": ("Namorala Pandereteiras",), "tags": ("folk",)}), ("21:15", "Percussió amb Kabum", "music", {"performers": ("Kabum",)}), ("21:30", "Ball folk amb Hidra", "music", {"performers": ("Hidra",), "tags": ("folk", "dance")}), ("23:15", "Percussió amb Kabum", "music", {"performers": ("Kabum",)}), ("23:30", "Ball folk amb La Coixinera", "music", {"performers": ("La Coixinera",), "tags": ("folk", "dance")})],
    21: [("12:00", "Punt de trobada de música d'arrel tradicional", "music", {"tags": ("folk", "community")}), ("21:00", "Concert amb Koré", "music", {"performers": ("Koré",)}), ("23:30", "Ball de gralles amb Els Quatrevents", "music", {"performers": ("Els Quatrevents",), "tags": ("folk", "dance")})],
}
FOLK_CLAIM_TITLES = {
    (15, "22:00"): ("Concert amb La Cosina", "Concert amb La Cosina"),
    (15, "23:30"): ("Concert amb Germà Negre", "Concert amb Germà Negre"),
    (16, "11:00"): ("Contes amb Susagna Navó · Contes que volten el món", "Contes amb Susagna Navó: “Contes que volten el món”"),
    (16, "17:30"): ("IX Combat de Glosa de la Vila de Gràcia", "IX Combat de glosa de la Vila de Gràcia"),
    (16, "21:15"): ("Percussió amb Kabum", "Percussió amb Kabum"),
    (16, "21:30"): ("Concert amb SOLC", "Concert amb SOLC"),
    (16, "23:15"): ("Percussió amb Kabum", "Percussió amb Kabum"),
    (16, "23:30"): ("Concert amb Pepet i Marieta", "Concert amb Pepet i Marieta"),
    (17, "11:00"): ("Animació musical amb Jaume Barri", "Animació musical amb Jaume Barri"),
    (17, "19:00"): ("Taller de danses europees amb Ilaria Poddine", "Taller de danses europees amb Ilaria Poddine"),
    (17, "22:00"): ("Ball Folk amb Liv Hallum", "Ball folk amb Liv Hallum"),
    (18, "11:00"): ("Animació musical amb Bon vent! d’Ebri Knight", "“Bon vent!”: animació musical amb Ebri Knight"),
    (18, "19:30"): ("Taller de rumba amb Derrumband", "Taller de rumba amb Derrumband"),
    (18, "21:45"): ("Percussió amb Tabalers de la Diabòlica de Gràcia", "Percussió amb Tabalers de La Diabòlica de Gràcia"),
    (18, "22:00"): ("Concert amb Derrumband", "Concert amb Derrumband"),
    (18, "23:45"): ("Percussió amb Tabalers de la Diabòlica de Gràcia", "Percussió amb Tabalers de La Diabòlica de Gràcia"),
    (19, "11:00"): ("Contes amb Susagna Navó · Contes que fan la festa", "Contes amb Susagna Navó: “Contes que fan la festa”"),
    (19, "21:15"): ("Percussió amb Kabum", "Percussió amb Kabum"),
    (19, "21:30"): ("Concert amb Eskamot", "Concert amb Eskamot"),
    (19, "23:15"): ("Percussió amb Kabum", "Percussió amb Kabum"),
    (19, "23:30"): ("Concert amb Trèvol", "Concert amb Trèvol"),
    (20, "11:00"): ("Animació musical amb Filomena", "Animació musical amb Filomena"),
    (20, "18:00"): ("Taller de música gallega amb Namorala Pandereteiras", "Taller de música gallega amb Namorala Pandereteiras"),
    (20, "21:15"): ("Percussió amb Kabum", "Percussió amb Kabum"),
    (20, "21:30"): ("Ball Folk amb Hidra", "Ball folk amb Hidra"),
    (20, "23:15"): ("Percussió amb Kabum", "Percussió amb Kabum"),
    (20, "23:30"): ("Ball Folk amb La Coixinera", "Ball folk amb La Coixinera"),
    (21, "12:00"): ("Punt de trobada de música d’arrel tradicional", "Punt de trobada de música d’arrel tradicional"),
    (21, "21:00"): ("Premi Enna Jove - Concurs Desconnecta de Lluïsos de Gràcia · Koré!", "Concert amb Koré"),
    (21, "23:30"): ("Ball de gralles amb Els Quatrevents", "Ball de gralles amb Els Quatrevents"),
}
for festival_day, rows in FOLK.items():
    for row in rows:
        hm, title, event_type, *rest = row
        options = rest[0] if rest else {}
        rejected = ()
        if festival_day == 18 and title.startswith("Bon vent"):
            rejected = (("los40-roundup", "2026-08-18T20:00:00+02:00", None, "Plaça del Folk", "Lower-ranked roundup conflicts with CAT and District at 11:00."),)
        if festival_day == 18 and title == "Concert amb Derrumband":
            rejected = (("los40-roundup", "2026-08-18T21:30:00+02:00", None, "Plaça del Folk", "Lower-ranked roundup conflicts with CAT and District at 22:00."),)
        cat_title, district_title = FOLK_CLAIM_TITLES[(festival_day, hm)]
        add_event(f"2026-08-{festival_day:02d}", hm, title, "sol", event_type, f"CAT day page {CAT_IDS[festival_day]}; District PDF pp.22-25", primary=f"cat-folk-{festival_day}", primary_observed={"title": cat_title}, corroborating=(("district-pdf-2026", {"title": district_title}),), rejected=rejected, **options)
add_event("2026-08-19", "00:00", "Sessió de punxadiscos amb Soumeya", "sol", "music", "CAT day page 2090; District PDF p.24; festival day 18 by 06:00 boundary", primary="cat-folk-18", primary_observed={"title": "Sessió de PD amb Soumeya"}, corroborating=(("district-pdf-2026", {"title": "Sessió de punxadiscos amb Soumeya"}),), rejected=(("los40-roundup", "2026-08-18T23:00:00+02:00", None, "Plaça del Folk", "Lower-ranked roundup conflicts with CAT and District at 00:00."),), performers=("Soumeya",), tags=("electronic",))

# Equipment programme: District PDF pp.31-33.
batch("2026-08-17", "biblioteca", "District PDF p.31", [("18:00", "Contes de tots colors", "family", {"performers": ("Martha Escudero",), "tags": ("accessible",)})])
batch("2026-08-18", "biblioteca", "District PDF p.31", [("11:30", "Narració per correspondència", "family", {"performers": ("Laura Bernis",)})])
batch("2026-08-19", "biblioteca", "District PDF p.31", [("18:00", "Lectura, art i joc", "family", {"performers": ("Associació Maneno",)})])
batch("2026-08-20", "biblioteca", "District PDF p.31", [("18:00", "Gràcia se viste de cuentos", "family", {"end": "18:50", "performers": ("Alejandra Hurtado Cicarelli",)})])
for day, title in [(17, "Fusteria digital i construcció de l'instrument"), (18, "Disseny i fabricació amb tall làser"), (19, "Electrònica i programació per a la creació sonora"), (20, "Jam session i experimentació sonora"), (21, "Creació d'altaveus i concert participatiu")]:
    add_event(f"2026-08-{day:02d}", "10:30", title, "ateneu", "workshop", "District PDF pp.32-33", end="13:30", tags=("digital-fabrication",))

# Memory, police, other and inclusive activities: District PDF pp.36-43.
add_event("2026-08-17", "11:00", "Descoberta de la placa del carrer Providència", "providencia", "culture", "District PDF p.36", tags=("history",))
add_event("2026-08-17", "11:45", "Descoberta de la placa del carrer Tordera", "tordera", "culture", "District PDF p.36", tags=("history",))
for day in range(14, 22):
    iso_day = f"2026-08-{day:02d}"
    for hm in ("18:00", "19:00", "20:00", "21:00"):
        end_dt = (local(iso_day, hm) + timedelta(hours=1)).strftime("%H:%M")
        add_event(iso_day, hm, "Visita al refugi de la plaça del Diamant", "diamant", "culture", "District PDF p.36: daily 14-21 August", end=end_dt, tags=("history",))
    for hm in ("18:00", "18:30", "19:00", "19:30", "20:00", "20:30"):
        end_dt = (local(iso_day, hm) + timedelta(minutes=30)).strftime("%H:%M")
        add_event(iso_day, hm, "Visita al refugi de la plaça de la Revolució", "revolucio", "culture", "District PDF p.36: daily 14-21 August", end=end_dt, tags=("history",))
    for hm in ("11:00", "11:30", "12:00", "12:30", "17:30", "18:00", "18:30", "19:00"):
        end_dt = (local(iso_day, hm) + timedelta(minutes=30)).strftime("%H:%M")
        add_event(iso_day, hm, "Visita a la torre del campanar", "vila", "culture", "District PDF p.36: daily 14-21 August", end=end_dt, tags=("history",))
add_event("2026-08-20", "10:00", "Mostra de la Guàrdia Urbana i els Mossos d'Esquadra", "gran69", "family", "District PDF p.37", end="14:00")
add_event("2026-08-15", "10:00", "Pedalada popular pels carrers de Gràcia", "passeig-sant-joan", "sport", "District PDF p.37")
add_event("2026-08-15", "19:00", "Acte interconfessional", "joanic", "culture", "District PDF p.37")
add_event("2026-08-17", "18:00", "70a edició de l'Aplec de la sardana de Gràcia", "joanic", "music", "District PDF p.37", end="21:00", tags=("sardana", "dance"))
add_event("2026-08-21", "15:45", "Gimcana de Festa Major en homenatge a Gaudí", "joanic", "family", "District PDF p.37", end="21:00", tags=("history",))
add_event("2026-08-16", "18:00", "Visita amb llengua de signes al refugi del Diamant", "diamant", "culture", "District PDF p.42", tags=("accessible", "history"))
add_event("2026-08-17", "10:00", "Visita guiada audiodescrita als carrers guarnits", "vila", "culture", "District PDF p.42", tags=("accessible",))
add_event("2026-08-18", "09:30", "Visita cognitivament accessible als carrers guarnits", "llibertat", "culture", "District PDF p.43", tags=("accessible",))
add_event("2026-08-18", "18:00", "Visita amb llengua de signes al campanar", "vila", "culture", "District PDF p.43", tags=("accessible", "history"))
add_event("2026-08-19", "10:00", "Ruta La Gràcia rumbera i industrial", "parroquia", "culture", "District PDF p.43", tags=("accessible", "history", "rumba"))

# Fairs: District PDF p.44, expanded to one event per published daily window.
for day in range(14, 22):
    add_event(f"2026-08-{day:02d}", "12:00", "Fira d'artesans de la Virreina", "virreina", "other", "District PDF p.44: 14-21 August", end="22:00", tags=("market",))
for day in range(15, 22):
    add_event(f"2026-08-{day:02d}", "10:00", "Fira d'artesans del Diamant", "diamant", "other", "District PDF p.44: 15-21 August", end="23:00", tags=("market",))
add_event("2026-08-14", "11:00", "Fira d'atraccions", "jardinets", "family", "District PDF p.44: general daily hours", end="23:00", tags=("fair",))
for day in range(15, 22):
    current = f"2026-08-{day:02d}"
    following = (date.fromisoformat(current) + timedelta(days=1)).isoformat()
    add_event(current, "11:00", "Fira d'atraccions", "jardinets", "family", "District PDF p.44: festival-day extended hours", end="02:00", end_day=following, tags=("fair",))

# Organizer-backed additions outside the District PDF.
add_event("2026-08-15", "20:00", "Festigàbal 2026 — dissabte", "sedeta", "music", "Heliogàbal homepage: 15 August entry", primary="heliogabal-festigabal", primary_observed={"title": "Festigàbal 2026", "venueName": "Jardins de La Sedeta"}, corroborating=(("beteve-guide", {"title": "Festigàbal 2026", "venueName": "Jardins de La Sedeta"}),), performers=("Ouineta", "Irieix", "Partiperes", "Habla de mi en Presente", "DJ Cobo"), tags=("festival",))
add_event("2026-08-16", "20:00", "Festigàbal 2026 — diumenge", "sedeta", "music", "Heliogàbal homepage: 16 August entry", primary="heliogabal-festigabal", primary_observed={"title": "Festigàbal 2026", "venueName": "Jardins de La Sedeta"}, corroborating=(("beteve-guide", {"title": "Festigàbal 2026", "venueName": "Jardins de La Sedeta"}),), performers=("Fades", "Gigi Ros", "Ypnosi", "Balma", "Ryna DJ"), tags=("festival",))
sorollada = add_event("2026-08-18", "21:00", "VIII Sorollada de Gràcia", "raspall", "music", "AgendaConcerts listing 12849", primary="sorollada-listing", verification="provisional", verification_note="Current specialist listing names the slot and lineup; controlling evidence still needs review.", performers=("Roko Banana", "Sotabosc", "Obaga", "Bóveda del Sol"), tags=("rock", "metal"))
sorollada["sourceIds"].append("sorollada-instagram")


def apply_day_of_reviews() -> dict[str, dict]:
    """Apply reviewed event evidence and retain an explicit audit result for every 18 August row."""
    reviews: dict[str, dict] = {}
    for event in EVENTS:
        if festival_day(event["schedule"]["start"]) != "2026-08-18":
            continue

        event["verification"]["lastVerifiedAt"] = DAY_OF_CHECKED_AT
        title = event["title"]
        if "cat-folk-18" in event["sourceIds"]:
            event["verification"]["note"] = (
                "The CAT organizer page was re-read on 18 August and still lists this exact time, title, date, and Plaça del Sol; "
                "no controlling change notice was exposed at the snapshot."
            )
            reviews[event["id"]] = {
                "result": "confirmed-current",
                "checkedSourceIds": ("cat-folk-18",),
                "evidence": "Current CAT organizer page still lists the exact 18 August slot at Plaça del Sol; no change notice was exposed.",
            }
        elif title == "Narració per correspondència":
            end = local("2026-08-18", "12:30").isoformat()
            event["revision"] = 2
            event["schedule"]["end"] = end
            event["schedule"]["endStatus"] = "source-provided"
            event["sourceIds"].extend(["biblioteca-narracio-2026", "biblioteca-vila-status"])
            event["claims"].append(
                {
                    "sourceId": "biblioteca-narracio-2026",
                    "outcome": "accepted",
                    "observed": {
                        "title": event["title"],
                        "start": event["schedule"]["start"],
                        "end": end,
                        "venueName": event["venue"]["name"],
                        "status": "scheduled",
                    },
                    "note": "Current venue event detail gives 18 August 2026, 11:30, one-hour duration, the library venue, and organizer.",
                }
            )
            event["verification"] = {
                "status": "verified",
                "lastVerifiedAt": DAY_OF_CHECKED_AT,
                "note": (
                    "Current venue event detail confirms the canonical slot and one-hour duration. The venue page carries a general "
                    "indefinite-strike warning, but it does not cancel this event; recheck immediately before travel."
                ),
            }
            reviews[event["id"]] = {
                "result": "confirmed-current-with-operational-caveat",
                "checkedSourceIds": ("biblioteca-narracio-2026", "biblioteca-vila-status"),
                "evidence": "Venue event detail confirms 18 August at 11:30 for one hour; venue page has a general strike-impact warning but no event cancellation.",
            }
        elif title == "VIII Sorollada de Gràcia":
            event["claims"].append(
                {
                    "sourceId": "sorollada-instagram",
                    "outcome": "corroborating",
                    "observed": {"title": "VIII Sorollada"},
                    "note": "Public organizer-post metadata confirms the 18 August edition and the four performers, but does not state the time or venue.",
                }
            )
            event["verification"]["note"] = (
                "The organizer post confirms the 18 August edition and lineup, but 21:00 and Plaça del Raspall remain supported only "
                "by a specialist listing; the event therefore remains provisional."
            )
            reviews[event["id"]] = {
                "result": "partial-current-evidence",
                "checkedSourceIds": ("sorollada-instagram", "sorollada-listing"),
                "evidence": "Organizer post confirms 18 August and lineup, not time or venue; exact slot remains specialist-listing-only.",
            }
        else:
            checked = ["fundacio-agenda-2026", "beteve-guide"]
            reason = (
                "Fundació's August calendar exposes no event rows for 18 August, and the current Betevé guide does not provide an "
                "event-level controlling confirmation or change notice; absence is not cancellation evidence."
            )
            if "gegantons" in title.lower():
                checked = ["fundacio-agenda-2026", "gegants-passejada"]
                reason = (
                    "The Gegants organizer page confirms the recurring tradition but says each year's route comes from the official "
                    "programme; it exposes no 2026 day-of schedule or change notice."
                )
            elif title == "Assaig dels Castellers de la Vila de Gràcia":
                checked = ["fundacio-agenda-2026", "cvg-home-2026"]
                reason = "The Castellers organizer site exposes no event-grain 18 August rehearsal listing or day-of change notice."
            elif title.startswith("Ràdio Gràcia"):
                checked = ["fundacio-agenda-2026", "radio-gracia-festa-major"]
                reason = "Ràdio Gràcia's official Festa Major archive exposes no 2026 Rovira event page or day-of change notice."
            elif title == "Visita cognitivament accessible als carrers guarnits":
                checked = ["fundacio-agenda-2026", "llibertat-commission-page"]
                reason = "The current Llibertat commission page exposes no event timetable or accessible-visit change notice."
            short_note = "No rank-1/2 event listing or change notice was found in the day-of review; the District PDF remains sole canonical evidence, so this row stays provisional."
            if "gegantons" in title.lower():
                short_note = "The organizer confirms the recurring gegantons tradition, but exposes no 2026 day-of schedule or change notice; the District PDF remains sole slot evidence."
            elif title == "Assaig dels Castellers de la Vila de Gràcia":
                short_note = "The Castellers site exposes no 18 August event listing or change notice; the District PDF remains sole canonical evidence, so this row stays provisional."
            elif title.startswith("Ràdio Gràcia"):
                short_note = "Ràdio Gràcia exposes no 2026 Rovira event page or change notice; the District PDF remains sole canonical evidence, so this row stays provisional."
            event["verification"]["note"] = short_note
            reviews[event["id"]] = {
                "result": "unresolved-provisional",
                "checkedSourceIds": tuple(checked),
                "evidence": reason,
            }

    if len(reviews) != 40:
        raise RuntimeError(f"day-of review must cover exactly 40 rows, got {len(reviews)}")
    return reviews


def festival_day(start: str) -> str:
    value = datetime.fromisoformat(start).astimezone(TZ)
    if value.time() < time(6):
        value -= timedelta(days=1)
    return value.date().isoformat()


DAY_OF_REVIEWS = apply_day_of_reviews()


def write_outputs() -> None:
    pdf = ROOT / ".cache" / "district-programme-2026.pdf"
    text = ROOT / ".cache" / "district-programme-2026.txt"
    if not pdf.exists() or not text.exists():
        raise SystemExit("missing extracted District evidence; run the two source-extraction commands in README.md")
    if hashlib.sha256(pdf.read_bytes()).hexdigest() != "5fbf87290322a225e6ccd04cd9033ed56af5e1c9997c90bd5ec1008edfdf394d":
        raise SystemExit("District PDF hash drifted; stop and review before rebuilding")
    extracted = text.read_text(encoding="utf-8")
    required_locators = ["<!-- page 5 -->", "<!-- page 9 -->", "<!-- page 17 -->", "<!-- page 22 -->", "<!-- page 31 -->", "<!-- page 36 -->", "<!-- page 44 -->", "Sessió de punxadiscos amb Soumeya", "Visites al refugi de la plaça del Diamant"]
    missing = [item for item in required_locators if item not in extracted]
    if missing:
        raise SystemExit(f"District text extraction is incomplete: {missing}")
    sources = sorted(SOURCES, key=lambda item: item["id"])
    events = sorted(EVENTS, key=lambda item: item["id"])
    payload = {
        "schemaVersion": "1.0.0",
        "edition": 2026,
        "timezone": "Europe/Madrid",
        "generatedAt": GENERATED_AT,
        "lastVerifiedAt": max(item["verification"]["lastVerifiedAt"] for item in events),
        "coverage": {
            "status": "partial",
            "note": "All explicitly timed District event-grain items plus reviewed organizer additions; 23 commission schedules and untimed items remain unverified.",
        },
        "sources": sources,
        "events": events,
    }
    (ROOT / "agenda.2026.json").write_text(json.dumps(payload, ensure_ascii=False, indent=2, sort_keys=True) + "\n", encoding="utf-8", newline="\n")

    with (ROOT / "source-ledger.csv").open("w", encoding="utf-8", newline="") as handle:
        fields = ["id", "publisher", "kind", "authorityRank", "url", "retrievedAt", "updatedAt", "contentSha256", "etag", "locator", "rightsBasis", "rightsLicense", "rightsNote"]
        writer = csv.DictWriter(handle, fieldnames=fields, lineterminator="\n")
        writer.writeheader()
        for item in sources:
            writer.writerow({
                "id": item["id"], "publisher": item["publisher"], "kind": item["kind"], "authorityRank": item["authorityRank"], "url": item["url"], "retrievedAt": item["retrievedAt"], "updatedAt": item["updatedAt"] or "", "contentSha256": item["contentSha256"] or "", "etag": item["etag"] or "", "locator": item["locator"], "rightsBasis": item["rights"]["basis"], "rightsLicense": item["rights"].get("license") or "", "rightsNote": item["rights"]["note"],
            })

    day_counts = Counter(festival_day(item["schedule"]["start"]) for item in events)
    type_counts = Counter(item["type"] for item in events)
    venue_counts = Counter(item["venue"]["name"] for item in events)
    source_counts = Counter(sid for item in events for sid in item["sourceIds"])
    verification_counts = Counter(item["verification"]["status"] for item in events)
    review_counts = Counter(item["result"] for item in DAY_OF_REVIEWS.values())
    place_join_count = sum(1 for item in events if item["venue"]["placeId"])
    commission_names = ["Berga", "Ciudad Real", "Fraternitat de Baix", "Fraternitat de Dalt", "Joan Blanques de Baix", "Joan Blanques de Baix de Tot", "La Perla", "Llibertat", "Lluís Vives", "Mozart", "Perill", "Plaça del Poble Gitano", "Plaça de la Vila", "Plaça del Nord", "Plaça Rovira i Trias", "Placeta de Sant Miquel", "Progrés", "Providència", "Puigmartí", "Jesús / Sant Pere Màrtir", "Tordera", "Travessia de Sant Antoni", "Verdi"]
    lines = [
        "# Gràcia 2026 agenda coverage report", "", f"Generated: `{GENERATED_AT}`. Latest event verification: `{payload['lastVerifiedAt']}`. Canonical events: **{len(events)}**. Sources: **{len(sources)}**. Coverage status: **partial**.", "",
        "The dataset includes every explicitly timed event-grain item found in the reviewed 52-page District programme, with repeated daily sessions expanded, plus seven CAT day schedules, two Heliogàbal Festigàbal nights, and one provisional Sorollada listing. Duplicate accessibility listings were reconciled to the original event rather than double-counted; timed operational service windows are listed as exclusions below.", "",
        "## By festival day (06:00 boundary)", "", "| Festival day | Events |", "|---|---:|",
        *[f"| {key} | {value} |" for key, value in sorted(day_counts.items())], "",
        "## By event type", "", "| Type | Events |", "|---|---:|", *[f"| {key} | {value} |" for key, value in sorted(type_counts.items())], "",
        "## By venue", "", "| Venue | Events |", "|---|---:|", *[f"| {key} | {value} |" for key, value in venue_counts.most_common()], "",
        "## By event source", "", "| Source | Event references |", "|---|---:|", *[f"| {key} | {value} |" for key, value in source_counts.most_common()], "",
        "## Verification and map joins", "", *[f"- `{key}`: {value}" for key, value in sorted(verification_counts.items())], f"- Events joined to an existing decorated-space `placeId`: {place_join_count}.", f"- Events using source-backed non-map venue coordinates: {len(events) - place_join_count}.", "",
        "## 18 August day-of review", "",
        f"All **{len(DAY_OF_REVIEWS)}** queue rows were reviewed at `{DAY_OF_CHECKED_AT}`. The exact checked sources and result for each row are in `day-of-review-queue.csv`; an empty calendar or missing post is never treated as cancellation evidence.", "",
        *[f"- `{key}`: {value}" for key, value in sorted(review_counts.items())], "",
        "The current CAT organizer page confirms six Plaça del Sol slots. The Biblioteca Virtual event detail confirms Narració per correspondència at 11:30 with a one-hour duration; its venue page carries a general warning that opening may be affected by an indefinite strike, so the row is verified with an operational recheck caveat. The Sorollada organizer post confirms the 18 August edition and lineup but not its exact time or venue, so that row remains provisional. No current controlling cancellation or reschedule was found for the other rows, but no event-grain rank-1/2 confirmation was accessible either.", "",
        "## Commission coverage gaps", "", "No commission page exposed a commission-specific 2026 timetable during this review. An event merely located on a decorated street is not counted as commission-programme coverage. The following **23 commission schedules remain unverified**:", "", *[f"- {name}" for name in commission_names], "",
        "## Explicit exclusions and unresolved time ranges", "",
        "- Culture-popular exhibition at Oratori Sant Felip Neri (17–21 August): no source-backed opening time.",
        "- Loneliness-awareness panel at Pi i Margall/Escorial on 15 August: no start or end time.",
        "- Nit tranquil·la collective framework on 17 August: not a separate event; its explicitly timed component activities are included.",
        "- Ateneu project display and guided visits: no per-day opening times; the five timed workshops are included.",
        "- Quiet-visit, Punt Lila, Energy Control, pedestrian-zone, hydration and transport windows: operational services, not event-grain agenda records.",
        "- Fundació official app runtime programme: not captured; the public web agenda was incomplete and app-backend rights/lineage were not established.",
        "- Tasta Gràcia and other Betevé-discovered street activities: media-only leads without event-level primary confirmation in the reviewed sources.",
        "- S’Temple Bar and Cap Quadrat prior-chat leads: no verifiable current 2026 primary source.",
        "- Other public Instagram/Facebook cancellation and commission posts: no access-control bypass or bulk collection; unresolved rows require another manual check immediately before travel.", "",
        "## Rights and freshness caveats", "",
        "Only facts, short project-authored summaries, source URLs, hashes/ETags and names are stored. The District PDF, CAT, Heliogàbal, Fundació, Betevé, Biblioteca Virtual, organizer sites and social content are not redistributed. OSM-derived coordinates require ODbL attribution. The PDF was closed on 29 July; `day-of-review-queue.csv` now records the 18 August pass, but unresolved rows must not support definitely-live or push-notification claims.", "",
        "## Schema limitation", "", "Schema 1.0.0 cannot represent a tombstone or structured delta-review marker. This first snapshot has no removals. The validator therefore fails large deltas closed; a future schema revision is required before publishing true tombstones or approving exceptional time/venue moves.", "",
    ]
    (ROOT / "coverage-report.md").write_text("\n".join(lines), encoding="utf-8", newline="\n")

    with (ROOT / "day-of-review-queue.csv").open("w", encoding="utf-8", newline="") as handle:
        fields = ["festivalDay", "eventId", "start", "title", "venue", "verification", "sourceIds", "checkedAt", "reviewResult", "checkedSourceIds", "evidenceNote", "nextAction"]
        writer = csv.DictWriter(handle, fieldnames=fields, lineterminator="\n")
        writer.writeheader()
        for item in events:
            if festival_day(item["schedule"]["start"]) == "2026-08-18":
                review = DAY_OF_REVIEWS[item["id"]]
                next_action = (
                    "Recheck the controlling organizer or venue immediately before travel; do not notify as definitely live."
                    if item["verification"]["status"] != "verified" or review["result"] == "confirmed-current-with-operational-caveat"
                    else "No further action unless a newer controlling change notice appears."
                )
                writer.writerow({
                    "festivalDay": "2026-08-18",
                    "eventId": item["id"],
                    "start": item["schedule"]["start"],
                    "title": item["title"],
                    "venue": item["venue"]["name"],
                    "verification": item["verification"]["status"],
                    "sourceIds": ";".join(item["sourceIds"]),
                    "checkedAt": DAY_OF_CHECKED_AT,
                    "reviewResult": review["result"],
                    "checkedSourceIds": ";".join(review["checkedSourceIds"]),
                    "evidenceNote": review["evidence"],
                    "nextAction": next_action,
                })

    digest = hashlib.sha256((ROOT / "agenda.2026.json").read_bytes()).hexdigest()
    print(f"built {len(events)} events, {len(sources)} sources, sha256={digest}")


if __name__ == "__main__":
    write_outputs()
