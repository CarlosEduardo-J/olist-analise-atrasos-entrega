"""Funções geográficas. Aqui fica o cálculo da distância entre dois pontos."""

import numpy as np

RAIO_TERRA_KM = 6371.0


def haversine_km(lat1, lng1, lat2, lng2):
    """Distância em linha reta, em km, entre dois pontos da superfície da Terra.

    Usa a fórmula de Haversine. Recebe latitudes e longitudes em graus e aceita
    tanto números isolados quanto colunas do pandas (Series) ou arrays do numpy,
    o que permite calcular a distância de milhares de pedidos de uma vez.
    """
    # A fórmula trabalha com ângulos em radianos, e os dados vêm em graus
    lat1, lng1, lat2, lng2 = map(np.radians, [lat1, lng1, lat2, lng2])

    dif_lat = lat2 - lat1
    dif_lng = lng2 - lng1

    a = np.sin(dif_lat / 2) ** 2 + np.cos(lat1) * np.cos(lat2) * np.sin(dif_lng / 2) ** 2
    return 2 * RAIO_TERRA_KM * np.arcsin(np.sqrt(a))


if __name__ == "__main__":
    # Teste: São Paulo e Rio de Janeiro ficam a cerca de 360 km em linha reta
    sp = (-23.5505, -46.6333)
    rj = (-22.9068, -43.1729)
    print(f"São Paulo - Rio de Janeiro: {haversine_km(*sp, *rj):.0f} km")