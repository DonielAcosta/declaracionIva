# declaracionIva — Declaración IVA SENIAT (Forma 30)

Aplicación en Flutter para fotografiar facturas fiscales del SENIAT en Venezuela, acumular el Libro de Compras mes a mes, cerrar el período mensual y visualizar **exactamente cómo queda la pantalla de Créditos Fiscales (Forma 30)** lista para declarar en el portal del SENIAT.

## Funciones principales

1. **Captura por Cámara o Galería + OCR SENIAT**:
   - En **Android / iOS** extrae automáticamente Fecha, Comercio, RIF, Nº de Factura, Máquina Fiscal (`Z1F`/`ZZP`/Serie B), **Exento `(E)`**, **Base Imponible `16%` `(G)`**, **IVA `16%`** y **Total** de forma 100% offline con Google ML Kit.
   - Opcionalmente soporta **Gemini Vision API** (en pestaña *Contribuyente*) para leer tickets rotados o borrosos en móvil y escritorio.
   - Incluye visor interactivo con zoom sobre la foto de la factura para confirmar los montos.
2. **Validación automática de Titularidad y RIF**:
   - Detecta si una factura salió a nombre/cédula de otra persona (por ejemplo `V10252227` vs `V25237858`) y la excluye automáticamente para no contaminar tu declaración.
   - Advierte cuando en la factura imprimieron solo la cédula sin el dígito verificador del RIF.
3. **Cierre Mensual y Réplica Exacta del Portal SENIAT (Filas 10 a 26)**:
   - Muestra exactamente cada fila (`10` a `26`) y casilla (`30`, `33`, `34`, `35`, `36`, `70`, `37`, `71`, `20`, `39`) tal como se ve en el portal del SENIAT.
   - Botones de **Copiar** con formato estricto SENIAT (**sin puntos de mil y con coma decimal**, ej. `7883,39` y `54834,78`).
   - Cálculo de **Excedente del mes anterior (Casilla 20)**, **Prorrata automática (Casilla 37)** si hubo ventas exentas y proyección de **Autoliquidación**.

## Cómo ejecutar

```bash
cd /home/doniel/Documentos/declaracionIva

# Ejecutar en escritorio Linux:
/opt/flutter/bin/flutter run -d linux

# Ejecutar en teléfono Android conectado por USB o inalámbrico:
/opt/flutter/bin/flutter run

# Generar APK instalable para Android:
/opt/flutter/bin/flutter build apk --release
```
