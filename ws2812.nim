#[
  WS2812 / WS2812B multicolor LED driver for Nim (picostdlib)

  Description: Native Nim driver for WS2812 addressable RGB LEDs, based on a PIO
               state machine. Per-LED color and intensity, automatic reset pause
               between frames.
  Target:      RP2040 / RP2350
  Depends:     picostdlib, ws2812.pio
  Bus:         single wire, 800 kHz, driven by PIO
  Datasheet:   https://mm.digikey.com/Volume0/opasdata/d220001/medias/docus/8880/WS2812B.pdf
  Version:     0.4.0
  Tested:      0.3.0 on real hardware (December 2026), 0.4.0 to be tested
  Author:      Martin Andrea (Martinix75)

  Note: ws2812.pio comes from the Raspberry Pi pico-examples and keeps its own
        license (BSD-3-Clause, Copyright (c) 2020 Raspberry Pi (Trading) Ltd.).

  MIT License

  Copyright (c) 2025-2026 Martin Andrea (Martinix75)

  Permission is hereby granted, free of charge, to any person obtaining a copy
  of this software and associated documentation files (the "Software"), to deal
  in the Software without restriction, including without limitation the rights
  to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
  copies of the Software, and to permit persons to whom the Software is
  furnished to do so, subject to the following conditions:

  The above copyright notice and this permission notice shall be included in all
  copies or substantial portions of the Software.

  THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
  IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
  FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
  AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
  LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
  OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
  SOFTWARE.
]#

import std/[strutils]
import picostdlib
import picostdlib/hardware/[clocks, gpio, pio]
import picostdlib/pico/[time]
export pio

type
  LedCell* = object          # colore + intensita' di un singolo led
    color*: string           # formato "AA50FF" oppure "#AA50FF"
    intensity*: uint = 15    # 0..100 %

  Ws2812* = ref object       # una striscia di led
    pioIns: PioInstance
    pioSM: PioStateMachine
    numLed: int
    prontoDa: AbsoluteTime   # istante da cui si puo' iniziare un frame nuovo
    frameChiuso: bool        # true = l'ultimo frame e' completo (scritto da setLeds)
    buffer: seq[Color]       # la striscia in RAM, intensita' gia' applicata

  Color* = tuple[red, green, blue: uint8]
  LedConfig*[T: Color|string|uint32] = tuple[color: T, bright: int]  # colore + intensita' 0..100

const
  ws2812Ver* = "0.4.0"
  resetUs = 300'u64  # pausa di reset: 280us minimi dei WS2812B-V5 + margine
  codaUs = 270'u64   # dati ancora in viaggio dopo l'ultimo put: 9 led (8 in FIFO + 1) x 30us
  Red*:     Color = (255, 0, 0)
  Green*:   Color = (0, 255, 0)
  Blue*:    Color = (0, 0, 255)
  Yellow*:  Color = (255, 200, 0)
  Cyan*:    Color = (0, 200, 200)
  Magenta*: Color = (200, 0, 200)
  Orange*:  Color = (255, 100, 0)
  White*:   Color = (255, 255, 255)
  Off*:     Color = (0, 0, 0)

# Generato da pioasm a partire da ws2812.pio
{.push header: "ws2812.pio.h".}
proc ws2812_program_get_default_config(offset: uint): PioSmConfig {.importc.}

let
  ws2812_T1 {.importc.}: int  # parte iniziale del bit (cicli PIO)
  ws2812_T2 {.importc.}: int  # parte centrale
  ws2812_T3 {.importc.}: int  # coda
  ws2812_program {.importc.}: PioProgram
{.pop.}

# ------------- Procedure private ---------------------------------------------------
proc limita[T: SomeInteger](bright: T): uint32 =  # porta l'intensita' in 0..100
  uint32(clamp(bright, T(0), T(100)))

proc scala(color: Color; bright: uint32): Color =
  (uint8(color.red.uint32 * bright div 100),
   uint8(color.green.uint32 * bright div 100),
   uint8(color.blue.uint32 * bright div 100))

proc writeOneLed(ws: Ws2812; color: Color) =  # spedisce un led (formato GRB)
  let
    setled = (color.green.uint32 shl 24) or (color.red.uint32 shl 16) or (color.blue.uint32 shl 8)
  ws.pioIns.putBlocking(ws.pioSM, setled)

proc apriFrame(ws: Ws2812) =  # aspetta che i led abbiano agganciato il frame precedente
  busyWaitUntil(ws.prontoDa)

proc segnaScrittura(ws: Ws2812; frameChiuso: bool) =  # da chiamare dopo l'ultimo led scritto
  ws.prontoDa = getAbsoluteTime().delayedByUs(codaUs + resetUs)
  ws.frameChiuso = frameChiuso

proc show*(ws: Ws2812) =
  ## Manda il buffer ai led.
  ws.apriFrame()
  for colore in ws.buffer:
    ws.writeOneLed(colore)
  ws.segnaScrittura(frameChiuso = true)

proc chiudiFrame(ws: Ws2812; scritti: int) =  # spegne i led rimasti e spedisce
  for ledoff in scritti..<ws.numLed:
    ws.buffer[ledoff] = Off
  ws.show()

proc parseColor[T](color: T): Color =
  when T is Color:
    result = color
  else:
    when T is string:
      let cifre = if color.startsWith('#'): color.len - 1 else: color.len
      assert cifre == 6, "Colore non valido: " & color
      let rgb = uint32(parseHexInt(color))
    else:
      let rgb = color
    result = (uint8((rgb shr 16) and 0xFF), uint8((rgb shr 8) and 0xFF), uint8(rgb and 0xFF))

# ------------- Procedure pubbliche -------------------------------------------------
proc newWs2812*(pioIns: PioInstance; pin: Gpio; numLed: int): Ws2812 =
  ## Prepara PIO, state machine e pin per una striscia di `numLed` led.
  let offset = pioIns.addProgram(ws2812_program.addr)
  let sm = pioIns.claimUnusedSm()  # si ferma con un messaggio se non ce n'e' una libera
  pioIns.gpioInit pin
  pioIns.setPindirs(sm, {pin}, Out)

  var cfg = ws2812_program_get_default_config offset
  cfg.setSideSetPins pin
  cfg.setFifoJoin PioFifoJoin.JoinTx  # FIFO TX da 8 word invece di 4
  # MSB per primo, ricarica automatica ogni 24 bit (un led RGB)
  cfg.setOutShift(shiftRight = false, autopull = true, pullThreshold = 24)

  # 800 kbit/s, qualunque sia il clock di sistema
  let cyclesPerBit = ws_2812_T1 + ws_2812_T2 + ws_2812_T3
  cfg.setClkdiv getHz(ClockIndex.ClockSys).float / (800_000.0 * cyclesPerBit.float)

  pioIns.init(sm, offset, cfg)
  pioIns.enable sm
  Ws2812(pioIns: pioIns, pioSM: sm, numLed: numLed,
         prontoDa: getAbsoluteTime().delayedByUs(resetUs),
         buffer: newSeq[Color](numLed))

proc initWs2812*(pioIns: PioInstance; pin: Gpio; numLed: int): Ws2812 {.deprecated: "usa newWs2812".} =
  newWs2812(pioIns, pin, numLed)

proc setOneLed*[T: Color|string|uint32](ws: Ws2812; color: T; bright: uint = 90) =
  ## Scrive il PROSSIMO led della fila (non un led a scelta): chiamate di seguito
  ## riempiono i led 1, 2, 3...; dopo una pausa si riparte dal primo.
  ## Non passa dal buffer: per un led a scelta usare setPixel + show.
  if ws.frameChiuso: ws.apriFrame()
  ws.writeOneLed(scala(parseColor(color), limita(bright)))
  ws.segnaScrittura(frameChiuso = false)

proc setPixel*[T: Color|string|uint32](ws: Ws2812; indice: int; color: T; bright: uint = 90) =
  ## Colora nel buffer il led `indice` (il primo e' 0). Si vede solo dopo `show`.
  if indice >= 0 and indice < ws.numLed:
    ws.buffer[indice] = scala(parseColor(color), limita(bright))

proc setLeds*[T: Color|string|uint32](ws: Ws2812; colors: openArray[T]; bright: uint = 90) =
  ## Array di colori, stessa intensita' per tutti. I led non indicati vengono spenti.
  let num_led_real = min(colors.len, ws.numLed)
  for ledon in 0..<num_led_real:
    ws.buffer[ledon] = scala(parseColor(colors[ledon]), limita(bright))
  ws.chiudiFrame(num_led_real)

proc setLeds*[T: Color|string|uint32](ws: Ws2812; leds: openArray[LedConfig[T]]) =
  ## Array di coppie (colore, intensita').
  let num_led_real = min(leds.len, ws.numLed)
  for ledon in 0..<num_led_real:
    ws.buffer[ledon] = scala(parseColor(leds[ledon].color), limita(leds[ledon].bright))
  ws.chiudiFrame(num_led_real)

proc setLeds*(ws: Ws2812; leds: openArray[LedCell]) =
  ## Array di LedCell (colore + intensita' per singolo led).
  let num_led_real = min(leds.len, ws.numLed)
  for ledon in 0..<num_led_real:
    ws.buffer[ledon] = scala(parseColor(leds[ledon].color), limita(leds[ledon].intensity))
  ws.chiudiFrame(num_led_real)

when isMainmodule:
  ## Test schede con LED multicolore WS2812
  ## Sequenza: per ogni LED (uno solo acceso alla volta) rosso -> verde -> blu,
  ## pausa 600ms tra un colore e l'altro. Poi tutti i LED bianchi.
  ## Fasi 3-5: frame consecutivi, limite di intensita', setOneLed dopo setLeds.
  ## Fasi 6-7: setPixel e show.
  import picostdlib
  import picostdlib/pico/[time]

  const
    ledPin    = 0.Gpio   # <-- cambia con il pin DIN della scheda
    numLed    = 8
    pausaMs   = 600
    luminosita = 100      # 0..100, tienila bassa per il test (bianco = 3 canali a piena)

  stdioInitAll()

  let strip = newWs2812(pio0, ledPin, numLed)

  proc spegniTutti() =
    var tutti: array[numLed, Color]   # inizializzato a (0,0,0) = spento
    strip.setLeds(tutti, luminosita.uint)

  proc accendiSoloLed(indice: int; colore: Color) =
    var frame: array[numLed, Color]   # tutti spenti
    frame[indice] = colore
    strip.setLeds(frame, luminosita.uint)

  spegniTutti()
  sleepMs(pausaMs)

  # --- Fase 1: un LED alla volta, R -> G -> B ---
  for i in 0 ..< numLed:
    for colore in [Red, Green, Blue]:
      accendiSoloLed(i, colore)
      sleepMs(pausaMs)
    spegniTutti()          # spegne il LED prima di passare al successivo
    sleepMs(pausaMs div 2)

  # --- Fase 2: tutti bianchi ---
  var bianchi: array[numLed, Color]
  for i in 0 ..< numLed:
    bianchi[i] = White
  strip.setLeds(bianchi, luminosita.uint)

  sleepMs(2000)
  # --- Fase 3: due frame di fila senza pausa -> deve restare VERDE ---
  var rossi, verdi: array[numLed, Color]
  for i in 0 ..< numLed:
    rossi[i] = Red
    verdi[i] = Green
  strip.setLeds(rossi, 30)
  strip.setLeds(verdi, 30)
  sleepMs(3000)
  # --- Fase 4: intensita' 256 = limitata a 100 -> BLU pieno ---
  var blu: array[numLed, Color]
  for i in 0 ..< numLed:
    blu[i] = Blue
  strip.setLeds(blu, 256)
  sleepMs(3000)
  # --- Fase 5: setOneLed subito dopo setLeds -> primo led ROSSO, altri BLU ---
  strip.setLeds(blu, 30)
  strip.setOneLed("#FF0000", 30)

  sleepMs(3000)
  # --- Fase 6: setPixel da solo non cambia niente (2 s tutti BLU), poi show -> primo led VERDE, altri BLU ---
  strip.setLeds(blu, 30)
  strip.setPixel(0, Green, 30)
  strip.setPixel(numLed, Red, 30)    # fuori striscia: ignorato
  sleepMs(2000)
  strip.show()
  sleepMs(3000)
  # --- Fase 7: un led ROSSO che corre su sfondo BLU ---
  for i in 0 ..< numLed:
    strip.setPixel(i, Blue, 10)
  for giro in 0 ..< 10:
    for i in 0 ..< numLed:
      strip.setPixel(i, Red, 50)
      strip.show()
      sleepMs(150)
      strip.setPixel(i, Blue, 10)
  strip.show()

  # Resta acceso: i dati restano latchati sui LED
  while true:
    sleepMs(1000)
