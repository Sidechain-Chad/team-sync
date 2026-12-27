// The one-off key an add-card box sends with its card. A card can be saved
// although its answer never arrives, so the box keeps the title to try again;
// with the same key, the server knows it already has that card.
//
// A changed title gets a new key: it would be lost if the server answered with
// the card as it was first sent.
export function createKeyFor(box, title) {
  if (!box.dataset.createKey || box.dataset.createKeyTitle !== title) {
    // Not crypto.randomUUID, which is missing on a plain http:// address.
    box.dataset.createKey = [...crypto.getRandomValues(new Uint32Array(4))]
      .map((part) => part.toString(16).padStart(8, "0")).join("")
    box.dataset.createKeyTitle = title
  }
  return box.dataset.createKey
}
