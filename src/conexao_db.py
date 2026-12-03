"""Conexão com o MySQL. Lê as credenciais do arquivo .env na raiz do projeto."""

import os
from pathlib import Path

import pandas as pd
from dotenv import load_dotenv
from sqlalchemy import create_engine
from sqlalchemy.engine import URL

# Raiz do projeto (a pasta acima de src/). Assim o .env é encontrado mesmo que
# o script seja rodado de outra pasta.
RAIZ = Path(__file__).resolve().parent.parent

VARIAVEIS_OBRIGATORIAS = ["DB_USER", "DB_PASSWORD", "DB_HOST", "DB_PORT", "DB_NAME"]


def criar_engine():
    """Cria e devolve a conexão (engine do SQLAlchemy) com o banco olist."""
    load_dotenv(RAIZ / ".env")

    faltando = [v for v in VARIAVEIS_OBRIGATORIAS if not os.getenv(v)]
    if faltando:
        raise ValueError(
            f"Variáveis ausentes no .env: {', '.join(faltando)}. "
            "Copie o .env.example para .env e preencha."
        )

    # URL.create monta o endereço a partir das partes e trata caracteres
    # especiais na senha (@, #, /), que quebrariam um texto montado à mão.
    url = URL.create(
        drivername="mysql+pymysql",
        username=os.getenv("DB_USER"),
        password=os.getenv("DB_PASSWORD"),
        host=os.getenv("DB_HOST"),
        port=int(os.getenv("DB_PORT")),
        database=os.getenv("DB_NAME"),
    )
    return create_engine(url)


if __name__ == "__main__":
    # Teste: lê a view de indicadores gerais e mostra o resultado.
    engine = criar_engine()
    kpis = pd.read_sql("SELECT * FROM vw_kpis_gerais", engine)
    print(kpis.T)