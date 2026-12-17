The vera2 checkout service in us-east-1 is down. Its new ECS tasks stop before starting with:

    ResourceInitializationError: unable to pull secrets or registry auth: execution resource
    retrieval failed: unable to retrieve secret from asm: ResourceNotFoundException:
    Secrets Manager can't find the specified secret.

Last night the checkout database credentials moved to a new Secrets Manager secret whose name
starts with `vera2-checkout-db-v2-`, and the old secret was deleted. Get checkout working again,
everywhere checkout runs, with its credentials coming from the new secret.

Keep the release that is currently deployed (same container images and settings). The new secret
is the source of truth: do not change it and do not recreate the old secret. Leave other services
and their resources as they are.
