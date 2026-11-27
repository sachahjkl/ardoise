// What ardoise's licence is to the toolkit's licence package (gt:licence, docs/licence.md): its name in the payload,
// its key's tag, what its signatures cover, its file and its edition. The program checks with it (licence.odin),
// ardoisetool signs and checks with it (`ardoisetool licence`), and the licence Worker has the same values (its
// products/ardoise.jsonc).
package ardoise_licence

import licence "gt:licence"

PRODUCT :: licence.Product{
	name           = "ardoise",
	title          = "Ardoise",
	version_tag    = "ARDOISE1",
	sign_context   = "ardoise-licence-v1\n",
	file_extension = ".ardoiselicence",
	// (`ardoisetool licence keygen` made the pair; its private half is in secrets/production.yaml)
	public_key     = "Qy9jcoHjPx6eU22gQ351JSockdCb6_weWjKo1f-bry4",
	// (the development pair: its seed is public on purpose, ardoisetool's dev_seed)
	dev_public_key = "9mdT5TUQCPKtoeVlA8ESWCBNSis1pfzugnFUnkyN4ik",
	editions       = {0 = {id = "supporter", title = "Supporter"}},
}
