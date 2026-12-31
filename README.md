# RAW Studio

App iOS française de développement RAW, version améliorée et **non officielle**
construite autour de [LibRaw](https://github.com/LibRaw/LibRaw) 0.22.3,
bibliothèque libre de décodage RAW (double licence LGPL-2.1 ou CDDL-1.0,
au choix de l'utilisateur de la bibliothèque).

LibRaw est compilé directement dans l'app : le workflow de build récupère le
tag 0.22.3 officiel, puis Xcode compile ses sources C++ avec l'app SwiftUI.
Aucun décodage natif iOS n'est utilisé pour le RAW.

## Fonctions

- Ouvrir un ou plusieurs RAW depuis Fichiers (DNG, CR2, CR3, NEF, ARW, RAF,
  ORF, RW2, PEF, SRW, X3F, IIQ, 3FR…) ou Photos
- Aperçu intégré au fichier, comparaison avant/après
- Métadonnées : boîtier, objectif, dimensions, ISO, vitesse, ouverture,
  focale, date, GPS quand présent
- **Auto professionnel (1.6, bouton Analyser toujours réactif)** : prise de photo dans l'app ou import,
  analyse automatique complète (histogramme, contre-jour, hautes lumières,
  ombres, dominante, vignettage des coins, voile, horizon, peau probable,
  bruit, netteté, métadonnées objectif/focale/ouverture/ISO), puis
  application de **tous les réglages pro un par un, dans l'ordre du
  métier, progression et diagnostic affichés à chaque étape** :
  correction d'objectif, distorsion, vignettage, aberration chromatique,
  exposition, récupération des hautes lumières, **halo du soleil
  détecté et réduit localement en douceur, sans disque gris ni anneau
  (1.5 : plafonds auto bas partout après test réel trop agressif en 1.4)**, débouchage des ombres,
  balance des blancs température et teinte, balance des noirs, point
  blanc, tons moyens, gamma, courbe générale, courbe par canal RVB,
  contraste, clarté, texture, déhaze, vibrance, saturation globale,
  HSL teinte/saturation/luminance pour rouge, orange, jaune, vert, bleu
  et magenta, teinte globale, noir et blanc si adapté, bruit luminance,
  bruit couleur, netteté et masquage, grain si adapté, redressement de
  l'horizon, recadrage suggéré. Rapport pro réglage par réglage, valeurs
  affichées, curseurs manuels pour tout, avant/après, annuler/refaire
  l'auto, auto à l'import réglable, lot analysé photo par photo
- Exposition EV, température, teinte, contraste, saturation, vibrance,
  hautes lumières, ombres, netteté, noir et blanc
- Qualité de dématriçage LibRaw (rapide à maximale), récupération des hautes
  lumières, réduction du bruit FBDD
- Styles : Naturel, Punchy, Portrait, Paysage, Noir et blanc
- Recadrage par format et resserrement, rotation
- Export JPEG, TIFF ou PNG en pleine résolution, enregistrement dans Photos,
  export en lot avec les mêmes réglages
- Liste des boîtiers reconnus par LibRaw, avec recherche
- **L'original n'est jamais écrasé** : import en copie dans l'app, exports
  séparés avec le suffixe `_developpe`

## Limites honnêtes

- LibRaw décode et dématrice ; le développement fin (courbes locales,
  masques, profils d'objectif complets) reste le domaine de darktable sur
  ordinateur.
- LibRaw est compilé sans libjpeg ni LCMS : certains DNG compressés en
  JPEG lossy peuvent échouer, la sortie est en sRGB 8 bits.
- IPA non signé : signer avec AltStore, SideStore ou un certificat personnel
  avant installation. iOS 17 minimum.

## Build

GitHub Actions, runner macOS : récupération de LibRaw 0.22.3, XcodeGen,
archive Release non signée, packaging `Payload/` en `.ipa`, artefact
`RAWStudio-1.0-NON-SIGNE` (nom historique, IPA 1.6 dedans).
