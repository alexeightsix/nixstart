## What it is
Carts with 50+ items time out at payment because checkout makes one pricing call per item, about 31s against a 30s gateway limit [Linear] [comment by Jordan Lee, 2026-12-16].

## Where it stands
In Review, owned by Sam Rivera. PR #88 batches the calls (60 items: 31s to 1.2s) [PR #88]. Changes were requested and chunking was added since [review by jlee] [PR #88]. One check fails: e2e-checkout [PR #88].

## What was decided
- Keep the 30s gateway timeout and batch instead [meeting Checkout v2 standup 05:40].
- Chunk batches at 100 items, the endpoint's cap [meeting Pricing API sync 12:03].

## What's blocking
- e2e-checkout fails; Sam says it is the known flaky test ACME-147 [PR #88].
- Open question: what happens when one item in a batch fails [review by jlee].
- This ticket blocks ACME-145 (Apple Pay) [Linear].

## Who's involved
Sam Rivera (assignee), Jordan Lee (reviewer), Priya Natarajan (creator), Mina Okafor (pricing).
