## Esempi per ws2812 0.4.0: effetti per D-Clock e per l'albero di Natale.
## Girano in continuazione; su USB viene scritto il nome dell'effetto in corso.
import picostdlib
import picostdlib/pico/[time]
import ws2812

const
  ledPin = 0.Gpio    # <-- cambia con il pin DIN della scheda
  numLed = 4         # <-- quanti led hai collegato
  lum    = 30'u      # intensita' generale 0..100

  # D-Clock: un colore per ogni valore della cifra, da 0 a 9
  coloriCifra = ["FFFFFF", "FF0000", "FFC800", "00FF00", "00C8C8",
                 "0000FF", "C800C8", "FF6400", "FF0064", "64FF00"]

  Primavera: Color = (80, 255, 40)
  Estate:    Color = (255, 180, 0)
  Autunno:   Color = (255, 60, 0)
  Inverno:   Color = (40, 120, 255)

var seme = 2463534242'u32

# ------------- Attrezzi ------------------------------------------------------------
proc casuale(limite: int): int =
  ## Numero a caso 0..limite-1 (xorshift, senza std/random).
  seme = seme xor (seme shl 13)
  seme = seme xor (seme shr 17)
  seme = seme xor (seme shl 5)
  result = int(seme mod limite.uint32)

proc mescola(a, b: Color; perc: int): Color =
  ## Colore intermedio: perc = 0 da' a, perc = 100 da' b.
  result.red = uint8((a.red.int * (100 - perc) + b.red.int * perc) div 100)
  result.green = uint8((a.green.int * (100 - perc) + b.green.int * perc) div 100)
  result.blue = uint8((a.blue.int * (100 - perc) + b.blue.int * perc) div 100)

proc arcobaleno(pos: int): Color =
  ## Ruota dei colori: pos 0..255 (oltre ricomincia).
  let p = pos and 255
  if p < 85:
    result = mescola(Red, Green, p * 100 div 85)
  elif p < 170:
    result = mescola(Green, Blue, (p - 85) * 100 div 85)
  else:
    result = mescola(Blue, Red, (p - 170) * 100 div 86)

proc tutti(strip: Ws2812; colore: Color; bright: uint) =
  for i in 0 ..< numLed:
    strip.setPixel(i, colore, bright)

# ------------- Effetti per D-Clock -------------------------------------------------
proc cifre(strip: Ws2812) =
  ## Ogni led fa una cifra: conta da 1995 a 2012, colore in base al valore.
  for numero in 1995 .. 2012:
    var resto = numero
    for i in countdown(3, 0):            # dalle unita' alle migliaia
      strip.setPixel(i, coloriCifra[resto mod 10], lum)
      resto = resto div 10
    strip.show()
    sleepMs(700)

proc bandiera(strip: Ws2812) =
  ## Verde, bianco, rosso: si accende un led alla volta.
  let colori = [Green, White, White, Red]
  strip.tutti(Off, 0)
  strip.show()
  for i in 0 ..< min(numLed, colori.len):
    strip.setPixel(i, colori[i], lum)
    strip.show()
    sleepMs(400)
  sleepMs(2500)

proc stagioni(strip: Ws2812) =
  ## Passa da una stagione all'altra sfumando.
  let colori = [Primavera, Estate, Autunno, Inverno]
  for s in 0 ..< colori.len:
    let dopo = colori[(s + 1) mod colori.len]
    strip.tutti(colori[s], lum)
    strip.show()
    sleepMs(1000)
    for perc in 0 .. 100:
      strip.tutti(mescola(colori[s], dopo, perc), lum)
      strip.show()
      sleepMs(15)

# ------------- Effetti per l'albero ------------------------------------------------
proc cometa(strip: Ws2812) =
  ## Un led che corre lasciando la scia.
  for giro in 0 ..< 12:
    for testa in 0 ..< numLed:
      strip.tutti(Off, 0)
      strip.setPixel((testa + numLed - 2) mod numLed, Cyan, 2)
      strip.setPixel((testa + numLed - 1) mod numLed, Cyan, 10)
      strip.setPixel(testa, White, 50)
      strip.show()
      sleepMs(110)

proc giraArcobaleno(strip: Ws2812) =
  ## I colori scorrono lungo la striscia.
  for passo in 0 ..< 768:
    for i in 0 ..< numLed:
      strip.setPixel(i, arcobaleno(passo + i * 256 div numLed), lum)
    strip.show()
    sleepMs(10)

proc respiro(strip: Ws2812) =
  ## Rosso e verde alternati: quando uno sale l'altro scende.
  for giro in 0 ..< 4:
    for passo in 0 ..< 100:
      let livello = if passo < 50: passo else: 100 - passo     # 0..50..0
      for i in 0 ..< numLed:
        if i mod 2 == 0:
          strip.setPixel(i, Red, livello.uint)
        else:
          strip.setPixel(i, Green, uint(50 - livello))
      strip.show()
      sleepMs(20)

proc lucine(strip: Ws2812) =
  ## Albero verde tenue con lampi a caso rossi, oro e bianchi.
  let lampi = [Red, Orange, White]
  for giro in 0 ..< 60:
    strip.tutti(Green, 6)
    strip.setPixel(casuale(numLed), lampi[casuale(lampi.len)], 60)
    strip.show()
    sleepMs(uint32(50 + casuale(150)))

# ------------- Programma -----------------------------------------------------------
stdioInitAll()
let strip = newWs2812(pio0, ledPin, numLed)

while true:
  echo "D-Clock: colore per cifra"
  strip.cifre()
  echo "D-Clock: bandiera"
  strip.bandiera()
  echo "D-Clock: stagioni"
  strip.stagioni()
  echo "Albero: cometa"
  strip.cometa()
  echo "Albero: arcobaleno"
  strip.giraArcobaleno()
  echo "Albero: respiro rosso/verde"
  strip.respiro()
  echo "Albero: lucine"
  strip.lucine()
