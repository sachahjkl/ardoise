// What ardoise is to the toolkit's update package (gt:update, docs/updates.md): its name in the manifests and the
// release's file names, what its signatures cover, and the public half of its update key (`ardoisetool update keygen`;
// the private half is in secrets/production.yaml and the release workflow's secret UPDATE_SIGNING_KEY).
package ardoise_update

import update "gt:update"

PRODUCT :: update.Product{
	name         = "ardoise",
	sign_context = "ardoise-update-v1\n",
	public_key   = "d6ZaDI3BWHESaHlk9X5egQqYvzAIc4Wb726zQ8A8XWI",
}
