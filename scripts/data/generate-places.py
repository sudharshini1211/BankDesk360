"""Generates the State/City dependent picklists and the LWC data module from india-states-cities.json.
Run from the project root:  python3 scripts/data/generate-places.py
Writes:
  force-app/main/default/classes/IndiaPlaces.cls          (Apex check used before saving)
  force-app/main/default/lwc/nxIndiaPlaces/nxIndiaPlaces.js
"""
import json, os

ROOT = os.path.join('force-app', 'main', 'default')
data = json.load(open(os.path.join('scripts', 'data', 'india-states-cities.json')))
data.pop('_note', None)

# every city must be unique, because one picklist holds the cities of all states
seen = {}
for state, cities in data.items():
    for city in cities:
        assert city not in seen, city + ' is listed under ' + seen[city] + ' and ' + state
        seen[city] = state

def apex_class():
    rows = []
    for state, cities in data.items():
        quoted = ', '.join("'" + c.replace("'", "\\'") + "'" for c in cities)
        rows.append("        '" + state + "' => new List<String>{ " + quoted + " }")
    return ("/**\n * IndiaPlaces (GENERATED - do not edit by hand)\n"
            " * Source: scripts/data/india-states-cities.json -> python3 scripts/data/generate-places.py\n"
            " * Indian states / union territories and their cities, the same lists as the LWC module nxIndiaPlaces.\n"
            " * The State / City fields stay Text (Salesforce refused the Text -> Picklist change, issue #82), so the forms\n"
            " * show dependent dropdowns and Apex checks the pair with isValid() before saving.\n */\n"
            "public with sharing class IndiaPlaces {\n\n"
            "    /** State -> its cities. */\n"
            "    public static final Map<String, List<String>> CITIES_BY_STATE = new Map<String, List<String>>{\n"
            + ',\n'.join(rows) + "\n    };\n\n"
            "    /** True when the city is one of the listed cities of that state. */\n"
            "    public static Boolean isValid(String state, String city) {\n"
            "        return state != null && city != null && CITIES_BY_STATE.containsKey(state)\n"
            "            && CITIES_BY_STATE.get(state).contains(city);\n    }\n}\n")

open(os.path.join(ROOT, 'classes', 'IndiaPlaces.cls'), 'w').write(apex_class())
open(os.path.join(ROOT, 'classes', 'IndiaPlaces.cls-meta.xml'), 'w').write(
    '<?xml version="1.0" encoding="UTF-8"?>\n<ApexClass xmlns="http://soap.sforce.com/2006/04/metadata">\n'
    '    <apiVersion>62.0</apiVersion>\n    <status>Active</status>\n</ApexClass>\n')

lwc_dir = os.path.join(ROOT, 'lwc', 'nxIndiaPlaces')
os.makedirs(lwc_dir, exist_ok=True)
lines = ['// nxIndiaPlaces - Indian states / union territories and their cities (GENERATED - do not edit by hand).',
         '// Source: scripts/data/india-states-cities.json -> python3 scripts/data/generate-places.py',
         '// Apex class IndiaPlaces holds the same lists and checks the pair before saving.',
         '', 'const PLACES = ' + json.dumps(data, indent=4, ensure_ascii=False) + ';', '',
         '/** All states and union territories, in the order of the picklist. */',
         'export function stateNames() {', '    return Object.keys(PLACES);', '}', '',
         '/** The cities of one state; an empty list for an unknown state. */',
         'export function citiesOf(state) {', '    return PLACES[state] ? [...PLACES[state]] : [];', '}', '',
         '/** True when the city belongs to the state. */',
         'export function isValidPlace(state, city) {', '    return citiesOf(state).includes(city);', '}', '']
open(os.path.join(lwc_dir, 'nxIndiaPlaces.js'), 'w').write('\n'.join(lines))
open(os.path.join(lwc_dir, 'nxIndiaPlaces.js-meta.xml'), 'w').write(
    '<?xml version="1.0" encoding="UTF-8"?>\n<LightningComponentBundle xmlns="http://soap.sforce.com/2006/04/metadata">\n'
    '    <apiVersion>62.0</apiVersion>\n    <isExposed>false</isExposed>\n</LightningComponentBundle>\n')
print('states', len(data), 'cities', len(seen))
