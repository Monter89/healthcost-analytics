# Arma el dashboard en Metabase usando su API.
# Uso (desde la carpeta version-nico):  python metabase/crear_dashboard.py
import json
import time
import urllib.request
from pathlib import Path

lineas = (Path(__file__).parent.parent / '.env').read_text().splitlines()
env = dict(l.split('=', 1) for l in lineas if '=' in l and not l.startswith('#'))
URL = env.get('METABASE_URL', f"http://localhost:{env['METABASE_PORT']}")
TOKEN = None


def api(metodo, ruta, datos=None):
    req = urllib.request.Request(URL + ruta, method=metodo)
    req.add_header('Content-Type', 'application/json')
    if TOKEN:
        req.add_header('X-Metabase-Session', TOKEN)
    cuerpo = json.dumps(datos).encode() if datos is not None else None
    with urllib.request.urlopen(req, cuerpo) as r:
        texto = r.read()
    return json.loads(texto) if texto else None


# ---------------------------------------------------------
# Usuario y conexion a la base
# ---------------------------------------------------------
props = api('GET', '/api/session/properties')
if not props['has-user-setup']:
    r = api('POST', '/api/setup', {
        'token': props['setup-token'],
        'user': {'first_name': 'Admin', 'last_name': 'HealthCost',
                 'email': env['METABASE_USER'], 'password': env['METABASE_PASSWORD']},
        'prefs': {'site_name': 'HealthCost Analytics', 'site_locale': 'es', 'allow_tracking': False},
    })
TOKEN = api('POST', '/api/session', {'username': env['METABASE_USER'],
                                     'password': env['METABASE_PASSWORD']})['id']
api('PUT', '/api/setting/custom-formatting', {'value': {
    'type/Number': {'number_separators': ',.'},
    'type/Currency': {'currency': 'USD', 'currency_style': 'symbol'}}})

bases = [b for b in api('GET', '/api/database')['data'] if b['name'] == 'HealthCost']
base = bases[0] if bases else api('POST', '/api/database', {
    'engine': 'postgres', 'name': 'HealthCost',
    'details': {'host': env.get('DB_HOST', 'postgres-db'), 'port': 5432,
                'dbname': env['POSTGRES_DB'], 'user': env['POSTGRES_USER'],
                'password': env['POSTGRES_PASSWORD'],
                'schema-filters-type': 'inclusion', 'schema-filters-patterns': 'analytics'},
})
BASE = base['id']
api('POST', f'/api/database/{BASE}/sync_schema')

campos = {}
for _ in range(60):
    tablas = api('GET', f'/api/database/{BASE}/metadata')['tables']
    campos = {(t['name'], f['name']): f['id'] for t in tablas for f in t['fields']}
    if all(c in campos for c in [('fact_clinical_detail', 'cost'), ('dim_date', 'year_name'), ('prediccion_2020', 'alerta')]):
        break
    time.sleep(2)

# ---------------------------------------------------------
# Filtros globales
# ---------------------------------------------------------
FILTROS = {
    'anio': ('Año', 'dim_date', 'year_name', 'string/='),
    'tipo': ('Tipo de consulta', 'fact_encounters', 'encounter_class', 'string/='),
    'aseguradora': ('Aseguradora', 'dim_payer', 'payer_name', 'string/='),
    'genero': ('Género', 'dim_patient', 'gender', 'string/='),
}
for nombre, tabla, campo, _ in FILTROS.values():
    api('PUT', f'/api/field/{campos[(tabla, campo)]}', {'has_field_values': 'list', 'semantic_type': 'type/Category'})
    api('POST', f'/api/field/{campos[(tabla, campo)]}/rescan_values')

# valores que se mueven en el simulador: (nombre, valor inicial)
SIMULADOR = {
    'pacientes': ('% de pacientes a acompañar', 10),
    'baja': ('% que baja su gasto', 10),
}

# todas las preguntas usan las mismas tablas y los mismos filtros
DESDE = '''FROM analytics.fact_encounters
JOIN analytics.dim_date ON dim_date.date_key = fact_encounters.date_key
JOIN analytics.dim_payer ON dim_payer.payer_id = fact_encounters.payer_id
JOIN analytics.dim_patient ON dim_patient.patient_id = fact_encounters.patient_id
'''
ORG = 'JOIN analytics.dim_organization ON dim_organization.organization_id = fact_encounters.organization_id\n'
DET = 'JOIN analytics.fact_clinical_detail ON fact_clinical_detail.encounter_id = fact_encounters.encounter_id\n'
DONDE = 'WHERE TRUE [[AND {{anio}}]] [[AND {{tipo}}]] [[AND {{aseguradora}}]] [[AND {{genero}}]]\n'


def top10(tipo, medida, alias):
    # corto los nombres largos para que entren en el grafico
    nombre = "CASE WHEN LENGTH(description) > 42 THEN LEFT(description, 40) || '...' ELSE description END"
    return (f'SELECT {nombre} AS nombre, {medida} AS "{alias}"\n' + DESDE + DET + DONDE +
            f"AND fact_clinical_detail.item_type = '{tipo}'\nGROUP BY 1\nORDER BY 2 DESC\nLIMIT 10")


# ---------------------------------------------------------
# Preguntas: (titulo, visualizacion, formato, consulta, columna, fila, ancho, alto)
# ---------------------------------------------------------
PLATA = {'number_style': 'currency', 'currency': 'USD', 'currency_style': 'symbol', 'decimals': 0}
PORC = {'suffix': ' %', 'decimals': 1}
AZUL, VERDE, NARANJA, GRIS = '#2E6F9E', '#4C9F70', '#E08E45', '#B8C0C8'

PESTANIAS = {
    'KPIs Ejecutivos': [
        ('Costo total', 'scalar', {'Costo total': PLATA},
         'SELECT SUM(total_cost) AS "Costo total"\n' + DESDE + DONDE, 0, 0, 4, 3),
        ('Consultas', 'scalar', {},
         'SELECT COUNT(*) AS "Consultas"\n' + DESDE + DONDE, 4, 0, 4, 3),
        ('Pacientes atendidos', 'scalar', {},
         'SELECT COUNT(DISTINCT fact_encounters.patient_id) AS "Pacientes"\n' + DESDE + DONDE, 8, 0, 4, 3),
        ('Costo promedio por consulta', 'scalar', {'Costo promedio': PLATA},
         'SELECT AVG(total_cost) AS "Costo promedio"\n' + DESDE + DONDE, 12, 0, 4, 3),
        ('Costo promedio por paciente', 'scalar', {'Costo por paciente': PLATA},
         'SELECT SUM(total_cost) / NULLIF(COUNT(DISTINCT fact_encounters.patient_id), 0) AS "Costo por paciente"\n' + DESDE + DONDE, 16, 0, 4, 3),
        ('% cubierto por seguros', 'scalar', {'Cobertura': PORC},
         'SELECT 100.0 * SUM(covered_cost) / NULLIF(SUM(coverable_cost), 0) AS "Cobertura"\n' + DESDE + DONDE, 20, 0, 4, 3),
        ('¿En qué se va el costo?', 'pie', {'costo': PLATA},
         'SELECT v.concepto, SUM(v.costo) AS costo\n' + DESDE +
         "CROSS JOIN LATERAL (VALUES ('Consulta', encounter_cost), ('Procedimientos', procedures_cost), "
         "('Medicamentos', medications_cost)) AS v (concepto, costo)\n" + DONDE + 'GROUP BY 1\nORDER BY 2 DESC', 0, 3, 8, 8),
        ('Costo por tipo de consulta', 'row', {'Costo': PLATA},
         'SELECT encounter_class, SUM(total_cost) AS "Costo"\n' + DESDE + DONDE + 'GROUP BY 1\nORDER BY 2 DESC', 8, 3, 8, 8),
        ('Reparto del costo: pacientes en 10 grupos iguales', 'bar', {'% del costo': PORC},
         'WITH p AS (\n  SELECT fact_encounters.patient_id, SUM(total_cost) AS costo,\n'
         '         NTILE(10) OVER (ORDER BY SUM(total_cost) DESC) AS decil\n  ' + DESDE + DONDE +
         '  GROUP BY 1\n)\nSELECT CASE decil WHEN 1 THEN \'Más caros\' WHEN 10 THEN \'Más baratos\' ELSE decil::text END AS grupo,\n'
         '       100.0 * SUM(costo) / SUM(SUM(costo)) OVER () AS "% del costo"\nFROM p\nGROUP BY decil\nORDER BY decil', 16, 3, 8, 8),
    ],
    'Operación y Tendencias': [
        ('Consultas por año', 'line', {},
         'SELECT dim_date.year::text AS anio, COUNT(*) AS "Consultas"\n' + DESDE + DONDE + 'GROUP BY 1\nORDER BY 1', 0, 0, 12, 7),
        ('Costo por año', 'bar', {'Procedimientos': PLATA, 'Medicamentos': PLATA, 'Consulta': PLATA},
         'SELECT dim_date.year::text AS anio, SUM(procedures_cost) AS "Procedimientos", SUM(medications_cost) AS "Medicamentos", '
         'SUM(encounter_cost) AS "Consulta"\n' + DESDE + DONDE + 'GROUP BY 1\nORDER BY 1', 12, 0, 12, 7),
        ('Consultas por mes (todos los años)', 'bar', {},
         'SELECT dim_date.month_name AS mes, COUNT(*) AS "Consultas"\n' + DESDE + DONDE +
         'GROUP BY dim_date.month, 1\nORDER BY dim_date.month', 0, 7, 12, 7),
        ('Consultas por tipo y año', 'line', {},
         'SELECT dim_date.year::text AS anio, encounter_class, COUNT(*) AS "Consultas"\n' + DESDE + DONDE + 'GROUP BY 1, 2\nORDER BY 1, 2', 12, 7, 12, 7),
        ('Consultas por edad', 'bar', {},
         'SELECT age_group, COUNT(*) AS "Consultas"\n' + DESDE + DONDE + 'GROUP BY 1\nORDER BY 1', 0, 14, 12, 7),
        ('Costo promedio por consulta según edad', 'bar', {'Costo promedio': PLATA},
         'SELECT age_group, AVG(total_cost) AS "Costo promedio"\n' + DESDE + DONDE + 'GROUP BY 1\nORDER BY 1', 12, 14, 12, 7),
    ],
    'Clínico y Rankings': [
        ('Top 10 diagnósticos', 'row', {}, top10('Diagnostico', 'COUNT(*)', 'Casos'), 0, 0, 12, 8),
        ('Top 10 procedimientos por costo', 'row', {'Costo': PLATA},
         top10('Procedimiento', 'SUM(fact_clinical_detail.cost)', 'Costo'), 12, 0, 12, 8),
        ('Top 10 medicamentos por costo', 'row', {'Costo': PLATA},
         top10('Medicamento', 'SUM(fact_clinical_detail.cost)', 'Costo'), 0, 8, 12, 8),
        ('Top 10 centros de salud por costo', 'row', {'Costo': PLATA},
         'SELECT organization_name, SUM(total_cost) AS "Costo"\n' + DESDE + ORG + DONDE +
         'GROUP BY 1\nORDER BY 2 DESC\nLIMIT 10', 12, 8, 12, 8),
    ],
    'Cobertura y Geografía': [
        ('% cubierto por aseguradora', 'row', {'% cubierto': PORC},
         'SELECT payer_name, 100.0 * SUM(covered_cost) / NULLIF(SUM(coverable_cost), 0) AS "% cubierto"\n' + DESDE + DONDE +
         'GROUP BY 1\nORDER BY 2 DESC', 0, 0, 8, 8),
        ('Cubierto y no cubierto por aseguradora', 'bar', {'Cubierto': PLATA, 'No cubierto': PLATA},
         'SELECT payer_name, SUM(covered_cost) AS "Cubierto", SUM(coverable_cost - covered_cost) AS "No cubierto"\n' + DESDE + DONDE +
         'GROUP BY 1\nORDER BY SUM(coverable_cost) DESC', 8, 0, 10, 8),
        ('Costo total por tipo de seguro', 'pie', {'costo': PLATA},
         'SELECT payer_type, SUM(total_cost) AS costo\n' + DESDE + DONDE + 'GROUP BY 1\nORDER BY 2 DESC', 18, 0, 6, 8),
        ('¿Dónde viven los pacientes?', 'map', {},
         'SELECT dim_patient.city, AVG(dim_patient.lat) AS lat, AVG(dim_patient.lon) AS lon, '
         'COUNT(DISTINCT dim_patient.patient_id) AS pacientes\n' + DESDE + DONDE + 'GROUP BY 1', 0, 8, 12, 9),
        ('Costo por condado', 'row', {'Costo': PLATA},
         'SELECT dim_patient.county, SUM(total_cost) AS "Costo"\n' + DESDE + DONDE + 'GROUP BY 1\nORDER BY 2 DESC', 12, 8, 12, 9),
    ],
    'Predicción y Decisión': [
        ('1. Regresión lineal: ¿cuánto va a gastar cada paciente?', 'heading', {}, None, 0, 0, 24, 1),
        ('Lo que gastó cada paciente en 2018 y en 2019', 'scatter', {'Gasto 2018': PLATA, 'Gasto real 2019': PLATA, 'Estimado (la recta)': PLATA},
         'SELECT costo_2018 AS "Gasto 2018", costo_2019 AS "Gasto real 2019", estimado_2019 AS "Estimado (la recta)"\n'
         'FROM analytics.prueba_2019', 0, 1, 14, 9),
        ('Estimado si este año no gastó nada', 'scalar', {'a': PLATA}, 'SELECT a FROM analytics.regresion', 14, 1, 5, 3),
        ('Se suma por cada $1 que gastó', 'scalar', {'b': {**PLATA, 'decimals': 2}}, 'SELECT b FROM analytics.regresion', 19, 1, 5, 3),
        ('Parte del gasto que logra explicar', 'scalar', {'r2': {'suffix': ' %', 'decimals': 0}},
         'SELECT 100 * (1 - SUM((costo_2019 - estimado_2019) ^ 2) / SUM((costo_2019 - media) ^ 2)) AS r2\n'
         'FROM analytics.prueba_2019, (SELECT AVG(costo_2019) AS media FROM analytics.prueba_2019) m', 14, 4, 5, 3),
        ('Error promedio por paciente', 'scalar', {'error': PLATA},
         'SELECT AVG(ABS(costo_2019 - estimado_2019)) AS error FROM analytics.prueba_2019', 19, 4, 5, 3),
        ('**Cómo leerlo:** cada punto azul es un paciente y la línea naranja es lo que estima la regresión. '
         'Si el punto está arriba de la línea, gastó más de lo estimado.', 'text', {}, None, 14, 7, 10, 3),
        ('2. Alerta temprana: ¿a quién seguir de cerca en 2020?', 'heading', {}, None, 0, 10, 24, 1),
        ('¿Cuántas veces se repite un gasto alto?', 'row', {'% que se repite': {'suffix': ' %', 'decimals': 0}},
         'SELECT motivo, repite AS "% que se repite" FROM analytics.motivos ORDER BY 2 DESC', 0, 11, 9, 9),
        ('El 10% de pacientes más caros de 2019', 'table', {'Gastó en 2019': PLATA, 'Estimado 2020': PLATA},
         'SELECT patient_name AS "Paciente", motivo AS "Motivo principal", alerta AS "Alerta",\n'
         '       costo_2019 AS "Gastó en 2019", estimado_2020 AS "Estimado 2020"\n'
         'FROM analytics.prediccion_2020\nWHERE es_caro\nORDER BY repite DESC, costo_2019 DESC', 9, 11, 15, 9),
        ('3. Simulador: ¿cuánto se ahorra si acompañamos a los más caros? (cambiar los valores arriba)', 'heading', {}, None, 0, 20, 24, 1),
        ('Gasto estimado 2020', 'scalar', {'estimado': PLATA},
         'SELECT SUM(estimado_2020) AS estimado FROM analytics.prediccion_2020', 0, 21, 6, 4),
        ('Pacientes acompañados', 'scalar', {},
         'SELECT COUNT(*) AS pacientes FROM analytics.prediccion_2020 WHERE posicion <= {{pacientes}}', 6, 21, 6, 4),
        ('Ahorro', 'scalar', {'ahorro': PLATA},
         'SELECT SUM(estimado_2020) * {{baja}} / 100.0 AS ahorro\nFROM analytics.prediccion_2020\nWHERE posicion <= {{pacientes}}', 12, 21, 6, 4),
        ('Ahorro sobre el gasto total', 'scalar', {'parte': PORC},
         'SELECT {{baja}} * SUM(estimado_2020) FILTER (WHERE posicion <= {{pacientes}}) / SUM(estimado_2020) AS parte\n'
         'FROM analytics.prediccion_2020', 18, 21, 6, 4),
    ],
}

# opciones de cada grafico
VISUAL = {
    '¿En qué se va el costo?': {'pie.dimension': 'concepto', 'pie.metric': 'costo', 'pie.percent_visibility': 'inside',
                                'pie.colors': {'Procedimientos': AZUL, 'Medicamentos': NARANJA, 'Consulta': GRIS}},
    'Costo total por tipo de seguro': {'pie.dimension': 'payer_type', 'pie.metric': 'costo', 'pie.percent_visibility': 'inside',
                                       'pie.colors': {'Público': AZUL, 'Privado': VERDE, 'Sin seguro': NARANJA}},
    'Costo por año': {'graph.dimensions': ['anio'], 'graph.metrics': ['Procedimientos', 'Medicamentos', 'Consulta'],
                      'stackable.stack_type': 'stacked', 'graph.show_values': False,
                      'series_settings': {'Procedimientos': {'color': AZUL}, 'Medicamentos': {'color': NARANJA}, 'Consulta': {'color': GRIS}}},
    'Consultas por tipo y año': {'graph.dimensions': ['anio', 'encounter_class'], 'graph.metrics': ['Consultas'], 'graph.show_values': False},
    'Cubierto y no cubierto por aseguradora': {'graph.dimensions': ['payer_name'], 'graph.metrics': ['Cubierto', 'No cubierto'],
                                               'stackable.stack_type': 'stacked', 'graph.show_values': False,
                                               'series_settings': {'Cubierto': {'color': VERDE}, 'No cubierto': {'color': GRIS}}},
    '¿Dónde viven los pacientes?': {'map.type': 'pin', 'map.pin_type': 'markers', 'map.latitude_column': 'lat',
                                    'map.longitude_column': 'lon'},
    'Lo que gastó cada paciente en 2018 y en 2019': {
        'graph.dimensions': ['Gasto 2018'], 'graph.metrics': ['Gasto real 2019', 'Estimado (la recta)'],
        'graph.x_axis.title_text': 'Gasto 2018', 'graph.y_axis.title_text': 'Gasto 2019',
        'series_settings': {'Gasto real 2019': {'color': AZUL}, 'Estimado (la recta)': {'color': NARANJA}}},
    'El 10% de pacientes más caros de 2019': {'table.column_formatting': [
        {'columns': ['Alerta'], 'type': 'single', 'operator': '=', 'value': v, 'color': c, 'highlight_row': False}
        for v, c in [('Alta', '#E5735F'), ('Media', '#F2C14E'), ('Baja', '#9CCB9E')]]},
}


def configurar(titulo, tipo, formato, columnas):
    v = {'column_settings': {json.dumps(['name', c], separators=(',', ':')): f for c, f in formato.items()}}
    if tipo in ('bar', 'line', 'row'):
        v.update({'graph.dimensions': [columnas[0]], 'graph.metrics': [columnas[1]], 'graph.show_values': True, 'graph.label_value_frequency': 'all',
                  'graph.x_axis.labels_enabled': False, 'graph.y_axis.labels_enabled': False,
                  'series_settings': {columnas[1]: {'color': AZUL}}})
    v.update(VISUAL.get(titulo, {}))
    return v


# ---------------------------------------------------------
# Crear todo (si ya existia lo archiva y lo hace de nuevo)
# ---------------------------------------------------------
for c in api('GET', '/api/collection'):
    if c['name'] == 'HealthCost' and not c.get('archived'):
        api('PUT', f"/api/collection/{c['id']}", {'archived': True})
col = api('POST', '/api/collection', {'name': 'HealthCost'})['id']

tags = {k: {'id': k, 'name': k, 'display-name': n, 'type': 'dimension',
            'dimension': ['field', campos[(t, c)], None], 'widget-type': w}
        for k, (n, t, c, w) in FILTROS.items()}
tags.update({k: {'id': k, 'name': k, 'display-name': n, 'type': 'number', 'default': str(v), 'required': True}
             for k, (n, v) in SIMULADOR.items()})

tarjetas, pestanias = [], []
for i, (nombre, preguntas) in enumerate(PESTANIAS.items()):
    pestanias.append({'id': -(i + 1), 'name': nombre})
    for titulo, tipo, formato, sql, x, y, ancho, alto in preguntas:
        lugar = {'id': -(len(tarjetas) + 1), 'dashboard_tab_id': -(i + 1),
                 'col': x, 'row': y, 'size_x': ancho, 'size_y': alto}
        if tipo in ('heading', 'text'):
            tarjetas.append({**lugar, 'card_id': None, 'parameter_mappings': [], 'visualization_settings': {
                'virtual_card': {'name': None, 'display': tipo, 'visualization_settings': {}, 'dataset_query': {}, 'archived': False},
                'text': titulo}})
            continue
        usa = {k: t for k, t in tags.items() if '{{' + k + '}}' in sql}
        consulta = {'database': BASE, 'type': 'native', 'native': {'query': sql, 'template-tags': usa}}
        prueba = api('POST', '/api/dataset', consulta)
        if prueba.get('error'):
            raise SystemExit(f"{titulo}: {prueba['error']}")
        columnas = [c['name'] for c in prueba['data']['cols']]
        card = api('POST', '/api/card', {
            'name': titulo, 'display': tipo, 'collection_id': col, 'dataset_query': consulta,
            'visualization_settings': configurar(titulo, tipo, formato, columnas)})
        tarjetas.append({
            **lugar, 'card_id': card['id'], 'visualization_settings': {},
            'parameter_mappings': [{'parameter_id': k, 'card_id': card['id'],
                                    'target': ['dimension' if k in FILTROS else 'variable', ['template-tag', k]]} for k in usa]})

tablero = api('POST', '/api/dashboard', {'name': 'HealthCost Analytics', 'collection_id': col})
api('PUT', f"/api/dashboard/{tablero['id']}", {
    'width': 'full',
    'parameters': [{'id': k, 'name': n, 'slug': k, 'type': w, 'sectionId': w.split('/')[0]}
                   for k, (n, _, _, w) in FILTROS.items()] +
                  [{'id': k, 'name': n, 'slug': k, 'type': 'number/=', 'sectionId': 'number', 'default': [v]}
                   for k, (n, v) in SIMULADOR.items()],
    'tabs': pestanias, 'dashcards': tarjetas})

print(f"{sum(t['card_id'] is not None for t in tarjetas)} graficos. Dashboard: {URL}/dashboard/{tablero['id']}")
