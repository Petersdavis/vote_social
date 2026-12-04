# Vote Social — Feature Requirements (USER Perspective)

This document is the authoritative, exhaustive feature list for the Vote Social
application backend. It is derived from [`Readme.md`](Readme.md) (product summary,
core user capabilities, staged roadmap, ERD, and sitemap) and is written from the
**USER perspective**.

Every bullet follows the same shape:

> **USER** can *<do something>* … and *<what the SYSTEM must persist / enforce>*.

The right-hand clause is deliberate: it names the state the **SYSTEM** must
persist, which is the direct input to the **API** (endpoints, request/response
shapes, authorization rules) and the **SCHEMA** (tables, columns, constraints,
indexes). Each bullet therefore doubles as an acceptance criterion.

## Conventions used in this document

- **USER** — any authenticated actor. Where a bullet is role-specific the actor is
  named explicitly: **VOTER**, **CANDIDATE** (a user who administers a
  `CANDIDATE_PROFILE`), **ORG ADMIN** (a user who administers a
  `VOTING_ORGANIZATION`), **JOURNALIST**, **PLATFORM ADMIN**.
- **SYSTEM** — the Vote Social backend (Axum API + PostgreSQL/pgvector + Apalis
  background jobs).

---

## 1. Identity, Account & Session

- **USER** can register an account with an email address and password, and the
  **SYSTEM** persists a unique account record keyed by a stable user id with a
  hashed credential (never a plaintext password).
- **USER** can register or sign in with a third-party OAuth provider (Google), and
  the **SYSTEM** persists the external provider identity linked to exactly one
  account so the same person cannot silently create duplicate accounts.
- **USER** can verify ownership of their email address via a time-limited
  verification link, and the **SYSTEM** persists the verification status and
  timestamp on the account.
- **USER** can request a password reset and set a new password, and the **SYSTEM**
  persists single-use, expiring reset tokens and invalidates them on use.
- **USER** can sign in and receive a session/access token, and the **SYSTEM**
  persists session or refresh-token state so sessions can be revoked.
- **USER** can sign out, and the **SYSTEM** invalidates the session so the token
  can no longer be used.
- **USER** can view and update their own account security settings (password,
  linked OAuth providers, active sessions), and the **SYSTEM** enforces that only
  the account owner can read or change them.
- **USER** can delete (deactivate) their own account, and the **SYSTEM** persists
  the deactivation and defines what authored content is retained, anonymized, or
  removed.
- **PLATFORM ADMIN** can suspend or reinstate a USER account, and the **SYSTEM**
  persists the suspension state, reason, and acting admin.
- **SYSTEM** records an audit trail of security-relevant account events (signup,
  login, email verification, password change, suspension), persisted with actor,
  timestamp, and source metadata.

## 2. Personal Profile (CRUD)

- **USER** can create their personal profile (first name, last name, display
  name), and the **SYSTEM** persists it as a one-to-one record with the account.
- **USER** can read their own full profile, and the **SYSTEM** returns all
  profile fields including private ones (email, verification state, role flags).
- **USER** can update any editable profile field (name, avatar, bio, contact
  preferences), and the **SYSTEM** persists the change with an updated-at
  timestamp.
- **USER** can delete individual optional profile attributes (e.g. clear an
  avatar or bio), and the **SYSTEM** persists the cleared state distinctly from
  "never set".
- **USER** can set their home location by postal code, and the **SYSTEM**
  persists the normalized postal code plus the resolved city and province.
- **USER** can declare role flags on their profile — candidate, organization
  representative, journalist — and the **SYSTEM** persists each flag together
  with the supporting detail (candidate election, organization name, published
  article URL).
- **USER** can see a profile-completeness indicator, and the **SYSTEM** computes
  and persists whether the profile is complete enough to participate.
- **USER** can view another USER's public profile, and the **SYSTEM** exposes only
  public fields and never leaks email, credentials, or private verification data.
- **USER** can upload and replace an avatar image, and the **SYSTEM** persists the
  file reference and serves it from a stable URL.
- **USER** can choose whether their profile and activity are publicly visible,
  and the **SYSTEM** persists and enforces that visibility preference.

## 3. Trust, Verification & Role Promotion

- **USER** can verify their identity through a third-party identity verification
  service, and the **SYSTEM** persists the verification status, provider
  reference, and verification timestamp on the account.
- **USER** can see their own verification status and what remains to be verified,
  and the **SYSTEM** returns a per-check breakdown (email, identity, geolocation,
  domain).
- **USER** can have their location corroborated by IP/geolocation checks, and the
  **SYSTEM** persists the check result, observed region, and timestamp without
  storing raw IP addresses longer than needed.
- **USER** can request ownership of an unmanaged **CANDIDATE** profile through an
  emailed claim link, and the **SYSTEM** persists the claim request, the evidence
  supplied, its pending/approved/rejected state, and the resulting
  admin-ownership link once approved.
- **USER** can request ownership of a **VOTING_ORGANIZATION** through an emailed
  claim link, and the **SYSTEM** persists the claim request, the evidence
  supplied, its pending/approved/rejected state, and the resulting
  admin-ownership link once approved.
- **ORG ADMIN** can prove control of an official organization or campaign domain
  by publishing a DNS TXT record, and the **SYSTEM** persists the expected token,
  the observed record, the verification result, and the verification timestamp.
- **PLATFORM ADMIN** can review, approve, or reject a promotion request (user →
  candidate admin, user → organization admin), and the **SYSTEM** persists the
  decision, reviewer, reason, and effective role grant. The decisions of a
  **PLATFORM ADMIN** supersede regular system behaviour.
- **SYSTEM** enforces that promotion to candidate or organization admin requires
  the stricter verification tier, and rejects privileged actions from accounts
  that have not met it.
- **USER** can be granted and revoked admin rights over a candidate profile or an
  organization, and the **SYSTEM** persists the many-to-many admin relationship
  with grant/revoke timestamps.
- **SYSTEM** persists that a candidate profile or organization may exist with
  **no** admin user (an unmanaged page) and still be publicly viewable.
- **USER** can earn verification-derived badges (e.g. verified constituent), and
  the **SYSTEM** persists the award and its provenance.

## 3a. Waitlist & Early Access (Stage 1)

- **USER** can join the waitlist by submitting an email address, and the
  **SYSTEM** persists a unique waitlist entry with the signup timestamp and
  acquisition source so demand can be measured.
- **USER** can complete the multi-step waitlist registration (email capture, then
  password or Google OAuth, then profile setup), and the **SYSTEM** persists
  progress so a partially completed signup can be resumed.
- **USER** can see a live count of how many people in their election set have
  already joined, and the **SYSTEM** persists a sparse per-election-set counter
  that is only surfaced when greater than zero.
- **USER** can opt in to launch and election-cycle announcements while joining
  the waitlist, and the **SYSTEM** persists that consent separately from the
  signup record.
- **PLATFORM ADMIN** can export and measure waitlist signups and acquisition
  tracking, and the **SYSTEM** persists the analytics identifiers needed to
  attribute each signup.

## 4. Civic Geography & Boundary Resolution

- **USER** can enter a Canadian postal code and receive the set of political
  boundaries that contain it, and the **SYSTEM** persists the postal-zone record
  and its resolved boundary links.
- **USER** can disambiguate when a postal code overlaps multiple districts at the
  same governance tier, and the **SYSTEM** persists the user's confirmed boundary
  memberships rather than guessing.
- **USER** can confirm their exact election-set memberships during profile setup,
  and the **SYSTEM** persists each confirmed membership with a confirmation
  timestamp and the boundary-set (tier) it belongs to.
- **USER** can see which governance tiers they belong to (municipal/regional,
  councilor, mayoral, provincial, federal), and the **SYSTEM** persists the tier
  metadata on each boundary.
- **USER** can see a live count of how many people in a given election set are
  waiting or registered, and the **SYSTEM** persists a per-boundary counter that
  is only surfaced when greater than zero.
- **SYSTEM** persists boundaries with a stable external identifier and canonical
  URL sourced from the OpenNorth Represent API, so imports are idempotent.
- **USER** can look up their assigned polling subdivision and polling station,
  and the **SYSTEM** persists the subdivision-to-station assignment and station
  address, hours, and accessibility details.
- **USER** can view an interactive polling-place map with walking directions and
  a voter ID guide for their confirmed boundaries, and the **SYSTEM** persists
  the station coordinates and the accepted-ID guidance surfaced for each
  election cycle.
- **PLATFORM ADMIN** can import and refresh municipalities, postal codes,
  boundaries, and polling data, and the **SYSTEM** persists import provenance and
  last-updated timestamps.

## 5. Elections, Races & Calendar

- **USER** can browse election cycles and the races within them, and the
  **SYSTEM** persists cycles (name, level, date) and races (cycle, boundary, tier,
  district name, election date).
- **USER** can see every election on their ballot for their confirmed boundaries,
  and the **SYSTEM** resolves races from the user's persisted boundary memberships.
- **USER** can view a personalized civic calendar of election dates, advance-poll
  windows, and events from followed candidates and organizations, and the
  **SYSTEM** persists events with start/end times, location, and source entity.
- **USER** can toggle the calendar between weekly and monthly views, and the
  **SYSTEM** supports date-range queries over persisted events.
- **CANDIDATE** can publish campaign events to their followers' calendars, and the
  **SYSTEM** persists the event, its owning candidate profile, and its visibility.
- **USER** can follow an election race, and the **SYSTEM** persists the
  subscription so race updates can be delivered later.
- **SYSTEM** persists election results and turnout data per race where available,
  so historical races remain queryable after election day.

## 6. Candidates & Candidate Profiles

- **USER** can browse candidate cards for their races, and the **SYSTEM** returns
  each candidate's name, race, issue badges, organization endorsements, and
  supporter counts.
- **USER** can open a candidate profile dossier, and the **SYSTEM** persists and
  returns the platform summary, bio/CV, media, disclosures, and voting record.
- **CANDIDATE** can create and update their platform summary and tagline, and the
  **SYSTEM** persists the content with authorship and revision timestamps.
- **CANDIDATE** can upload files (CV, resume, platform PDF, financial disclosure,
  media clips), and the **SYSTEM** persists each file's type, title, MIME type,
  URL, and owning candidate profile.
- **CANDIDATE** can delete or replace an uploaded file, and the **SYSTEM** persists
  the removal so stale links stop resolving.
- **CANDIDATE** can answer standardized survey questions once, and the **SYSTEM**
  persists each answer against the question and candidate so it can be reused
  across every surface that cites it.
- **USER** can compare candidates side by side on policy stances, and the
  **SYSTEM** persists a normalized stance value per candidate per policy.
- **USER** can inspect an incumbent's roll-call voting history, and the **SYSTEM**
  persists voting records linked to the candidate and the underlying motion.
- **USER** can see a candidate's response rate to constituent questions, and the
  **SYSTEM** derives and persists the counts needed to compute it.
- **USER** can see whether a candidate profile is claimed or unmanaged, and the
  **SYSTEM** persists the claim state on the profile.
- **USER** can watch bite-sized debate and town-hall clips indexed by issue, and
  the **SYSTEM** persists each clip's media reference, duration, and the issues
  it is indexed against.
- **USER** can see a candidate's key issues and "your vote" indicator on their
  card, and the **SYSTEM** derives both from persisted issue links and the
  viewer's own pledge record.
- **USER** can see a candidate's organization badges and unaffiliated-voter
  count on their card, and the **SYSTEM** derives them from persisted
  endorsements and pledge records.

## 7. Voting Organizations / Voting Blocks

- **USER** can browse voting organizations and their categories, and the
  **SYSTEM** persists organization name, category, verified domain, and
  subscriber count.
- **ORG ADMIN** can create and update their organization's profile, and the
  **SYSTEM** persists the changes with authorship and timestamps.
- **ORG ADMIN** can publish a pinned official announcement, and the **SYSTEM**
  persists the pinned post reference per organization.
- **ORG ADMIN** can publish an endorsed slate and candidate grades, and the
  **SYSTEM** persists each endorsement linking organization, candidate, race, and
  grade.
- **USER** can see which organizations endorse which candidates, and the
  **SYSTEM** returns endorsements scoped to the user's races.
- **USER** can see live counts of verified voters aligned with an organization
  versus independent voters, and the **SYSTEM** persists the pledge and
  membership data needed to compute those counts.
- **ORG ADMIN** can send opt-in blast communications to subscribers, and the
  **SYSTEM** persists the broadcast, its audience selection, and delivery status.
- **USER** can subscribe to or unsubscribe from an organization, and the
  **SYSTEM** persists the subscription state and mute flag.
- **USER** can read organization-published voter guides alongside candidate
  cards, and the **SYSTEM** persists each guide's owning organization, scope
  (boundary and race), and published content.
- **USER** can see an "unaffiliated voter" count next to organization-aligned
  counts, and the **SYSTEM** derives it from persisted pledges that name no
  organization.

## 8. Issues (Global Scope)

- **USER** can create an issue (global civic topic) with a title and slug, and the
  **SYSTEM** persists it with a unique slug and the authoring user.
- **USER** can read a searchable feed of issues ranked by recent activity, and the
  **SYSTEM** persists last-activity timestamps and popularity scores to support
  that ranking.
- **USER** can update or delete an issue they authored, and the **SYSTEM**
  enforces authorship (or admin delegation) before allowing the change.
- **CANDIDATE** and **ORG ADMIN** can publish an issue on behalf of their
  candidate profile or organization, and the **SYSTEM** persists both the acting
  user and the on-behalf-of entity.
- **USER** can upvote or downvote an issue, and the **SYSTEM** persists one vote
  per user per issue and maintains the aggregate score.
- **USER** can see a simplified "top issues by vote" list, and the **SYSTEM**
  supports ordering issues by persisted vote counts.
- **USER** can search issues by keyword, and the **SYSTEM** supports text search
  over persisted issue titles and summaries.
- **USER** can see which policies are attached to an issue, and the **SYSTEM**
  persists the issue-to-policy relationship.
- **USER** can see their own vote state on an issue, and the **SYSTEM** persists
  the per-user vote so the UI can show and toggle it.
- **USER** can see a global popularity score and a boundary-local vote count for
  each issue, and the **SYSTEM** persists both aggregates so the same issue can
  rank differently in different jurisdictions.

## 9. Policies (Jurisdiction-Scoped)

- **USER** can create a policy tagged to a parent issue, and the **SYSTEM**
  persists the policy with its issue link, governance tier, and boundary scope.
- **USER** can only see policies within their verified jurisdictional slice, and
  the **SYSTEM** enforces boundary-scoped filtering on every policy read.
- **USER** can read a policy's title, summary, code, and stance metadata, and the
  **SYSTEM** persists each field with the authoring user and on-behalf-of entity.
- **USER** can update or delete a policy they authored, and the **SYSTEM**
  enforces authorship and boundary scope on writes.
- **CANDIDATE** can attach an explicit stance to a policy, and the **SYSTEM**
  persists the stance value per candidate per policy.
- **USER** can see the subset of global issues that have active policies at a
  given governance tier, and the **SYSTEM** supports tier-scoped issue queries.
- **USER** can link a policy to the election race that debates it, and the
  **SYSTEM** persists the policy-to-race association.
- **USER** can see a policy's optional stance/position metadata, and the
  **SYSTEM** persists the stance value on the policy record itself in addition
  to any per-candidate stance.
- **USER** can see verified candidate Q&A replies with citations to the policies
  they reference, and the **SYSTEM** persists the reply-to-policy citation links
  so answers stay traceable to a stance.

## 10. Posts, Threads & Forum

- **USER** can create a post attached to an issue, a policy, a candidate, an
  organization, or a boundary, and the **SYSTEM** persists the post with all
  applicable attachment references.
- **USER** can reply to a post, and the **SYSTEM** persists the parent-post link
  so threads are reconstructable.
- **USER** can read a threaded conversation, and the **SYSTEM** returns replies
  ordered by persisted activity and vote score.
- **USER** can edit or delete their own post, and the **SYSTEM** persists the edit
  history or soft-delete state so moderation and audit remain possible.
- **USER** can upvote or downvote a post, and the **SYSTEM** persists one vote per
  user per post and maintains the aggregate score.
- **USER** can only post in forums for boundaries they have verified, and the
  **SYSTEM** enforces boundary membership on post creation.
- **SYSTEM** auto-assigns a boundary to a post when it can be inferred, and
  persists the assignment for scoped feeds.
- **CANDIDATE** and **ORG ADMIN** can mark a reply as an official response, and
  the **SYSTEM** persists the official flag and the responding entity.
- **CANDIDATE** and **ORG ADMIN** can pin a post within their own forum, and the
  **SYSTEM** persists the pinned state per forum.
- **USER** can report a post, and the **SYSTEM** persists the report, reason, and
  resolution state.
- **PLATFORM ADMIN** can moderate (hide, restore, remove) a post, and the
  **SYSTEM** persists the moderation action, actor, and reason.
- **SYSTEM** runs automated content moderation on new posts, and persists the
  moderation verdict and score alongside the content.
- **USER** can see a post's vote score and recent-activity timestamp, and the
  **SYSTEM** persists both so threads can be ranked by activity or by votes.
- **USER** can see a post's title and body, and the **SYSTEM** persists the
  authored content with its author and any on-behalf-of entity.
- **USER** can see a post's auto-assigned boundary, and the **SYSTEM** persists
  the boundary link so the post appears in the correct local feed.

## 11. Pledges (Voter & Organization)

- **VOTER** can pledge support to a candidate in a race, and the **SYSTEM**
  persists at most one pledge per voter per race.
- **VOTER** can pledge support to a voting organization in a race, and the
  **SYSTEM** persists the delegated pledge with a constraint that it is mutually
  exclusive with a direct candidate pledge in the same race.
- **VOTER** can choose to pledge publicly or anonymously, and the **SYSTEM**
  persists the visibility choice and only exposes identity when public.
- **VOTER** can change or withdraw a pledge before the election, and the
  **SYSTEM** persists the current pledge state and its history.
- **ORG ADMIN** can pledge their organization's support to a candidate in a race,
  and the **SYSTEM** persists at most one organization pledge per race.
- **SYSTEM** persists the pass-through count of voter pledges held by an
  organization in a race, so delegated support is visible on the candidate.
- **USER** can see aggregate pledge counts per candidate and per organization,
  and the **SYSTEM** maintains persisted counters consistent with pledge records.
- **SYSTEM** awards karma for casting a pledge, and persists the ledger entry
  linked to the pledge.
- **VOTER** can see their own pledge on a candidate card ("your vote" badge), and
  the **SYSTEM** resolves it from the persisted pledge for the viewer's race.
- **USER** can see a candidate's direct pledge count and delegated
  organization-pledge count separately, and the **SYSTEM** persists both
  counters on the candidate profile.

## 12. Lawn Signs, Volunteering & Supporter Actions

- **VOTER** can request a lawn sign or window poster from a candidate, and the
  **SYSTEM** persists the request with the voter's verified address context and
  status.
- **CANDIDATE** can view and update the status of sign requests (queued,
  delivered, declined), and the **SYSTEM** persists each status transition.
- **CANDIDATE** can see sign requests grouped and sorted by street, and the
  **SYSTEM** persists the address data needed for that ordering.
- **VOTER** can RSVP to a volunteer or canvass shift, and the **SYSTEM** persists
  the RSVP linked to the voter and the event.
- **VOTER** can cancel an RSVP, and the **SYSTEM** persists the cancellation.
- **CANDIDATE** can see the roster of volunteers for an event, and the **SYSTEM**
  returns persisted RSVPs scoped to the owning campaign.
- **CANDIDATE** can publish volunteer and canvass shifts, and the **SYSTEM**
  persists each shift's owning campaign, time window, location, and capacity.

## 13. Testimonials & Endorsements

- **VOTER** can write a testimonial for a candidate, and the **SYSTEM** persists
  the testimonial with author, candidate, body, and creation time.
- **VOTER** can edit or delete their own testimonial, and the **SYSTEM** enforces
  authorship on those operations.
- **USER** can read testimonials on a candidate profile, and the **SYSTEM**
  returns them with author attribution limited to what the author made public.
- **SYSTEM** restricts testimonials to verified constituents of the relevant
  boundary, and persists the verification basis for each testimonial.
- **CANDIDATE** can feature a testimonial on their profile, and the **SYSTEM**
  persists the featured selection.
- **USER** can report an abusive testimonial, and the **SYSTEM** persists the
  report for moderation.
- **USER** can see peer voter testimonials in the candidate profile sidebar, and
  the **SYSTEM** returns them ordered by recency with the author's public
  attribution only.

## 14. Messaging & Direct Communication

- **USER** can send a direct message to a candidate or organization, and the
  **SYSTEM** persists the message, sender, recipient entity, and timestamp.
- **USER** can read their message threads, and the **SYSTEM** returns persisted
  conversations ordered by most recent activity.
- **USER** can mark messages read/unread, and the **SYSTEM** persists per-user
  read state.
- **CANDIDATE** and **ORG ADMIN** can reply to constituent messages, and the
  **SYSTEM** persists replies in the same thread with the responding entity.
- **SYSTEM** enforces that only the participants of a thread can read it, and
  persists the participant list used for that authorization.
- **USER** can block or mute another user or entity, and the **SYSTEM** persists
  the block so messages are rejected or hidden.
- **SYSTEM** rate-limits outbound messaging per sender, and persists the counters
  used to enforce the limit.
- **USER** can start a conversation from a candidate profile, and the **SYSTEM**
  persists the thread with the candidate or organization as the recipient
  entity so replies stay attached to the right page.

## 15. Subscriptions & Notifications

- **USER** can follow a candidate, organization, election race, issue, or another
  user, and the **SYSTEM** persists a single subscription record per target with
  a target-type discriminator.
- **USER** can unfollow any target, and the **SYSTEM** persists the removal.
- **USER** can mute a subscription without unfollowing it, and the **SYSTEM**
  persists the mute flag separately from the subscription.
- **USER** can configure notification channels (email, push, in-app) and digest
  frequency, and the **SYSTEM** persists those preferences per user.
- **USER** can configure which event types notify them (replies, race updates,
  pledge shifts, badges, election reminders), and the **SYSTEM** persists the
  event-level opt-ins.
- **USER** can receive election-day and advance-poll reminders, and the
  **SYSTEM** persists scheduled notifications and their delivery state.
- **USER** can opt in to candidate and organization broadcasts, and the
  **SYSTEM** persists the opt-in so blasts only reach consenting subscribers.
- **SYSTEM** records notification delivery attempts and outcomes, and persists
  them for retry and audit.
- **SYSTEM** processes notification fan-out as background jobs, and persists job
  state so failures are retried rather than lost.
- **USER** can follow an issue, and the **SYSTEM** persists the issue as a
  subscription target so issue activity can drive notifications.
- **USER** can see their followed issues, candidates, and organizations in one
  dashboard list, and the **SYSTEM** returns them from the persisted
  subscription records.

## 16. Karma, Badges & Reputation

- **USER** can earn karma for contributions (upvoted posts, official replies,
  pledges, verified profile), and the **SYSTEM** persists every delta in an
  append-only ledger with a reason code and source reference.
- **USER** can view their karma total and history, and the **SYSTEM** derives the
  total from the persisted ledger.
- **USER** can earn milestone badges, and the **SYSTEM** persists badge
  definitions (slug, title, category, threshold) and per-user awards.
- **USER** can feature a badge on their profile, and the **SYSTEM** persists the
  featured selection.
- **SYSTEM** awards threshold-based badges automatically, and persists the award
  event so it is not granted twice.
- **PLATFORM ADMIN** can create or retire badge definitions, and the **SYSTEM**
  persists their active state without deleting historical awards.
- **USER** can see a badge's title, description, category, and icon, and the
  **SYSTEM** persists the badge definition separately from per-user awards so
  definitions can evolve without rewriting history.
- **USER** can see their karma history with a reason code and source reference
  for each entry, and the **SYSTEM** persists the append-only ledger rows those
  entries are rendered from.

## 17. Files & Media

- **USER** can upload a file (avatar, bio/CV, platform document, media clip,
  disclosure), and the **SYSTEM** persists the file record with uploader, owning
  entity, type, MIME type, URL, and timestamp.
- **USER** can only upload files on behalf of entities they administer, and the
  **SYSTEM** enforces that ownership on write.
- **USER** can delete a file they own, and the **SYSTEM** persists the deletion so
  the URL stops resolving.
- **SYSTEM** validates file type and size on upload, and persists the validation
  outcome.
- **USER** can browse the files attached to a candidate or organization, and the
  **SYSTEM** returns them grouped by file type.
- **USER** can see a file's title and MIME type before opening it, and the
  **SYSTEM** persists both so downloads can be labelled and filtered.
- **USER** can see which entity (candidate profile or organization) owns a file,
  and the **SYSTEM** persists the owning-entity reference alongside the uploader.

## 18. Search, Discovery & Feeds

- **USER** can search across issues, policies, posts, candidates, and
  organizations, and the **SYSTEM** supports keyword search over persisted
  content.
- **USER** can get a personalized feed ranked by their preferences, popularity,
  and recency, and the **SYSTEM** persists the signals (votes, activity
  timestamps, preferences) needed to compute that ranking.
- **USER** can filter the issue feed by governance tier and boundary, and the
  **SYSTEM** enforces the same scoping rules as direct reads.
- **USER** can take a short priorities quiz and receive ranked candidates and
  voter guides, and the **SYSTEM** persists the user's stated priorities and the
  resulting match scores.
- **USER** can generate a shareable personal ballot card, and the **SYSTEM**
  persists the selections behind the card so it can be regenerated.
- **USER** can see trending issues by velocity within a boundary, and the
  **SYSTEM** persists the time-series vote data needed to compute velocity.
- **USER** can see a searchable feed of issues ranked by recent activity and
  attached policies, and the **SYSTEM** persists the activity timestamps and
  policy links that ranking depends on.
- **USER** can see a simplified "top issues by vote" column, and the **SYSTEM**
  supports ordering by persisted vote counts scoped to the viewer's boundaries.
- **USER** can see organization and voter guides in the election summary sidebar,
  and the **SYSTEM** returns them from persisted guide records scoped to the
  viewer's boundaries.

## 19. Semantic Search & Embeddings (pgvector)

- **SYSTEM** generates vector embeddings for issues, policies, posts, candidate
  summaries, and organization descriptions, and persists them in the **same
  unified PostgreSQL schema** using the `pgvector` extension.
- **USER** can run semantic search over civic content, and the **SYSTEM** returns
  nearest-neighbour results from persisted embeddings with boundary scoping
  applied.
- **USER** can find related issues and policies by meaning rather than exact
  keywords, and the **SYSTEM** persists embedding metadata (model name,
  dimensions, source revision) so results stay reproducible.
- **SYSTEM** re-embeds content when the source text changes, and persists the
  embedding version so stale vectors are identifiable.
- **SYSTEM** backfills embeddings for imported content as a background job, and
  persists job progress so partial runs can resume.

## 20. Journalist & Press Tools

- **JOURNALIST** can declare their journalist role with a published article URL,
  and the **SYSTEM** persists the claim and its verification state.
- **JOURNALIST** can search a timestamped archive of candidate stances, forum
  answers, and roll-call votes, and the **SYSTEM** persists immutable timestamps
  on every authored record.
- **JOURNALIST** can retrieve riding-level issue velocity data, and the
  **SYSTEM** exposes the same persisted aggregates used by the in-app heatmaps.
- **USER** can embed a live riding summary widget on an external site, and the
  **SYSTEM** serves a public, read-only endpoint scoped to a boundary and cycle.
- **JOURNALIST** can compare candidates' stated stances against their recorded
  roll-call votes, and the **SYSTEM** persists both the stance and the vote
  record with immutable timestamps so the comparison is reproducible.
- **JOURNALIST** can search a timestamped archive of forum answers and official
  replies, and the **SYSTEM** persists immutable created/edited timestamps on
  every authored post so the archive cannot be silently rewritten.

## 21. Administration, Moderation & Audit

- **PLATFORM ADMIN** can manage users, candidates, organizations, issues,
  policies, and posts, and the **SYSTEM** persists every administrative action
  with actor, target, and reason.
- **PLATFORM ADMIN** can resolve reports and appeals, and the **SYSTEM** persists
  the resolution and notifies the affected users.
- **PLATFORM ADMIN** can trigger data imports and re-embeddings, and the
  **SYSTEM** persists job records and their outcomes.
- **SYSTEM** enforces role-based authorization on every write, and persists the
  role grants that authorization is derived from.
- **SYSTEM** keeps an append-only audit log for privileged operations, and
  persists it in the same unified schema.
- **PLATFORM ADMIN** can pre-populate candidates and organizations from
  Elections Canada, provincial, and municipal sources, and the **SYSTEM**
  persists each imported record with its source and import provenance.
- **PLATFORM ADMIN** can define admin-ownership rules for candidate and
  organization pages, and the **SYSTEM** persists the rule set that promotion
  checks are evaluated against.
- **PLATFORM ADMIN** can pre-populate known organizations and NGOs, and the
  **SYSTEM** persists each seeded organization with its category and source so
  it can be reconciled on later imports.
- **PLATFORM ADMIN** can maintain the election-cycle database, and the **SYSTEM**
  persists cycles and their races with the dates and tiers that drive every
  ballot and calendar view.

## 22. Platform-Wide Non-Functional Requirements

- **SYSTEM** exposes a health/readiness endpoint, and persists nothing that
  cannot be reconstructed from the unified schema.
- **SYSTEM** validates all request payloads at the API boundary, and persists
  only validated data.
- **SYSTEM** returns consistent, paginated list responses for every collection
  endpoint, and persists stable sort keys (ids, timestamps) to make pagination
  deterministic.
- **SYSTEM** runs schema changes as versioned migrations against the single
  unified schema, and persists the applied-migration state.
- **SYSTEM** processes long-running work (imports, embeddings, notifications,
  moderation) as background jobs, and persists job state for retry and
  observability.
- **SYSTEM** records structured logs and metrics for every request, and persists
  correlation identifiers so a user action can be traced end to end.
- **SYSTEM** keeps all relational and vector data in one PostgreSQL database
  (the pinned single unified schema), and persists every object listed in the
  traceability table below in that same schema — there is no second database and
  no separate vector store.
- **SYSTEM** exposes the same persisted aggregates to the in-app views and to
  public read-only widgets, and persists them once so the two surfaces cannot
  disagree.

---

## Traceability to the API and Schema

| Feature section | Primary API surface | Primary schema objects |
| --- | --- | --- |
| 1. Identity, Account & Session | `/auth/*`, `/me/security` | `user`, `user_credential`, `oauth_identity`, `session`, `audit_log` |
| 2. Personal Profile | `/me/profile` | `user`, `user_profile`, `file` |
| 3. Trust & Verification | `/me/verification`, `/admin/promotions` | `verification`, `domain_verification`, `entity_admin`, `entity_claim` |
| 3a. Waitlist & Early Access | `/waitlist`, `/admin/waitlist` | `waitlist_signup`, `boundary` (sparse counter) |
| 4. Civic Geography | `/postal-zones`, `/boundaries`, `/polling` | `postal_zone`, `boundary`, `user_boundary`, `polling_subdivision`, `polling_station` |
| 5. Elections & Calendar | `/elections`, `/races`, `/calendar` | `election_cycle`, `election_race`, `civic_event`, `election_result` |
| 6. Candidates | `/candidates` | `candidate_profile`, `candidate_survey_answer`, `voting_record`, `file` |
| 7. Organizations | `/organizations` | `voting_organization`, `org_endorsement`, `voter_guide` |
| 8. Issues | `/issues` | `issue`, `issue_vote` |
| 9. Policies | `/policies` | `policy`, `policy_stance` |
| 10. Posts & Forum | `/posts` | `post`, `post_vote`, `moderation_action` |
| 11. Pledges | `/pledges` | `voter_pledge`, `org_pledge` |
| 12. Lawn Signs & Volunteering | `/lawn-signs`, `/volunteer-shifts` | `lawn_sign_request`, `volunteer_shift`, `volunteer_rsvp` |
| 13. Testimonials | `/testimonials` | `testimonial` |
| 14. Messaging | `/messages` | `message_thread`, `message`, `user_block` |
| 15. Subscriptions & Notifications | `/subscriptions`, `/notifications` | `user_subscription`, `notification_settings`, `notification` |
| 16. Karma & Badges | `/me/karma`, `/badges` | `karma_ledger`, `badge_definition`, `user_badge` |
| 17. Files & Media | `/files` | `file` |
| 18. Search & Feeds | `/search`, `/feed` | `issue`, `policy`, `post`, `candidate_profile`, `voting_organization` |
| 19. Embeddings | `/search/semantic` | `embedding` (pgvector, same schema) |
| 20. Press Tools | `/press/*`, `/public/widgets/*` | `user`, `voting_record`, `post`, `issue` |
| 21. Administration & Audit | `/admin/*` | `audit_log`, `moderation_action`, `report`, `import_run` |
| 22. Non-Functional | `/health`, all endpoints | `_sqlx_migrations`, `background_job` |

> **Schema note (pinned):** every object in the right-hand column lives in the
> single unified PostgreSQL schema. The `embedding` table uses the `pgvector`
> extension in that same database — there is no separate vector store.

> **API note:** the concrete endpoints, methods, request/response data
> structures, and authorization rules that implement this feature list are
> specified in [`docs/API.md`](docs/API.md). That document maps one-to-one to the
> numbered sections above and is validated against this file by
> `scripts/validate-api.mjs`.
