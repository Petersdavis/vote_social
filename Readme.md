# Vote Social

A social media platform for elections that helps voters, candidates, and voting blocks/orgs connect around local political participation.

## Project Summary

Vote Social is a civic engagement platform centered on three core user groups:

1. **Candidates**
2. **Voting blocks / organizations**
3. **Voters**

The product combines candidate discovery, local public discussion, supporter pledges, election notifications, and direct communication tools in one place.

## Core User Capabilities

### Voters can

- Learn about candidates
- Read and write opinions in a hyper-local public forum with upvote/downvote mechanics
- Pledge voting support to a candidate or a voting block
- Receive notifications about upcoming elections, including polling locations
- Subscribe to notifications from candidates, threads, and organizations on an opt-in basis
- Communicate with candidates and organizations
- Leave candidate testimonials

### Candidates can

- Share their platform
- Answer surveys
- Share their bio / CV
- Share media
- Receive lawn sign requests
- Participate in forums

### Voting blocks / organizations can

- Send blast communications to subscribers
- Pledge voting block support to a candidate list
- Publish and pin official communication within their own forum

## Product Strategy

The launch plan should be staged so we can test market viability before investing in the heavier operational and data-maintenance work.

### Stage 1: Advanced Waitlist

Goal: validate demand, messaging, and early interest before building the full platform.

Required work:

- Build waitlist screens populated with realistic fake data to communicate the future product experience
- Establish a cohesive design language that can carry into the full app
- Set up Firebase for waitlist signup capture and basic user acquisition tracking

Success criteria:

- Users understand the product concept quickly
- Signups can be captured and measured
- We can test messaging, design, and interest without building the full backend

## Implementation Direction

The initial implementation will keep the public marketing and waitlist experience on Firebase Hosting while moving the application backend onto a separate VPS-hosted API stack.

### Deployment Split

- **Static frontend:** continue serving the website through Firebase Hosting
- **API / application backend:** deploy to the available VPS at `ssh ubuntu@51.161.103.215`
- **Database:** run PostgreSQL with `pgvector` for relational data and vector embeddings

### Backend Stack

The API layer will use:

- **Axum** as the web server framework
- **SQLx** for database access and query validation
- **Apalis + apalis-postgres** for background task processing

### Why this split

- Keeps the public site easy to deploy and update independently
- Separates the application API from the static frontend so the backend can evolve without disrupting hosting
- Supports vector search and embedding workflows directly in Postgres through `pgvector`
- Gives us a conventional Rust service stack for HTTP APIs, persistence, and async jobs

### Stage 2: Foundation Build

Goal: implement the minimum platform infrastructure needed for a reliable first release.

Required work:

1. Build and maintain an election-cycle database
2. Build a database of municipalities, Canadian postal codes, and polling associations
3. Pre-populate known organizations and NGOs
4. Pre-populate candidates by scraping materials from Elections Canada, Ontario, and municipal sources
5. Define admin ownership rules for candidates and organizations
6. Establish stronger verification flows for user promotion and trust

### Stage 3: Trust, Verification, and Management

Goal: ensure pages and communications are trustworthy and that ownership can be validated.

Requirements:

- Some candidates / organizations may exist without an admin user and function as unmanaged pages
- Promotion of a user to admin of a candidate campaign or organization requires stricter authentication
- DNS TXT record verification on official organization / campaign domains may be required
- User verification should include:
  - IP / geolocation checks
  - Optional identity verification
  - Email verification

### Stage 4: Engagement and Growth

Goal: expand communication, participation, and retention features.

Potential follow-up work:

- Notifications and subscription controls
- Candidate-to-voter messaging workflows
- Forum moderation tools
- Testimonials and endorsements
- Election reminders and polling location guidance

## Architecture & Diagrams

### Core Domain Abstraction: Global Issues vs. Jurisdiction-Scoped Policies

To make multi-tier federalism intuitive and allow voters to connect with relevant local peers, Vote Social separates civic topics into two first-order objects:

1. **`ISSUE` (Global Scope)**:
   - Top-level forum subjects (e.g., *Housing & Gentle Density*, *Transit & Mobility*, *Healthcare Access*, *Public Safety*, *Local Economy & Main Streets*).
   - Ranked on a user's feed via a composite function of **user preferences**, **popularity (vote counts)**, and **recent activity/relevance**.
2. **`POLICY` (Fixed Governance Scope — "Slice of the Federalist Pie")**:
   - Fixed to a specific governance tier (`Municipal` / `Regional` / `Provincial` / `Federal`) and jurisdiction (e.g., *City of Toronto*, *Province of Ontario*, *Government of Canada*).
   - Policies tag Issues (`ISSUE 1 ── * POLICY`). While similar policies may exist across different municipalities or provinces, users only ever see `POLICY` records within their verified jurisdictional slice.
   - In the **Election Summary (`/<toronto|ontario|canada>_<year>/summary`)** and **Election Center** views, the election URL scopes the view to the subset of global **Issues** that have active **Policies** attached at that tier of governance.

### 1. Entity Relationship Diagram (ERD)

The data model connects Canadian postal codes (`POSTAL_ZONE`) to multi-tier political boundaries (`ELECTION_SET` — Municipal Ward, Provincial Electoral District, and Federal Electoral District resolved via the OpenNorth Represent API). Because a postal code can overlap multiple districts at a given governance tier, users confirm their exact `ELECTION_SET` memberships (`USER_ELECTION_MEMBERSHIP`) during profile setup. A sparse `ELECTION_SET` collection (`electionSets/{setId}`) is dynamically created and maintained in Firestore with live `pending_user_count` counters (`count > 0`) as users join the waitlist.

## Top level entities

```mermaid
erDiagram
    %% ==========================================
    %% PAGE 1: PRIMARY ENTITIES & CORE GRAPH
    %% ==========================================

    %% --- Actors & Administration ---
    USER ||--o| CANDIDATE_PROFILE : "claims_and_manages"
    USER }o--o{ VOTING_ORGANIZATION : "administers"

    %% --- Issue Authorship (Direct or On Behalf Of) ---
    USER ||--o{ ISSUE : "authors"
    CANDIDATE_PROFILE ||--o{ ISSUE : "publishes_via_admin"
    VOTING_ORGANIZATION ||--o{ ISSUE : "publishes_via_admin"

    %% --- Policy Hierarchy & Authorship ---
    ISSUE ||--o{ POLICY : "tags_one_to_many"
    USER ||--o{ POLICY : "authors"
    CANDIDATE_PROFILE ||--o{ POLICY : "publishes_via_admin"
    VOTING_ORGANIZATION ||--o{ POLICY : "publishes_via_admin"

    %% --- Post Attachments & Authorship ---
    USER ||--o{ POST : "authors"
    CANDIDATE_PROFILE ||--o{ POST : "attached_to_or_published_by"
    VOTING_ORGANIZATION ||--o{ POST : "attached_to_or_published_by"
    ISSUE ||--o{ POST : "attached_to"
    POLICY ||--o{ POST : "attached_to"
    POST ||--o{ POST : "replies_to"

    %% --- Entity Definitions ---
    USER {
        string uid PK
        string email
        string first_name
        string last_name
        string postcode
        string city
        string province
        string_array boundary_urls "Confirmed OpenNorth boundary URLs"
        boolean is_candidate
        string candidate_election "nullable"
        boolean is_org_representative
        string organization_name "nullable"
        boolean is_journalist
        string published_article_url "nullable"
        boolean profileComplete
    }

    CANDIDATE_PROFILE {
        uuid id PK
        uuid election_race_id FK
        uuid claimed_by_user_id FK "nullable for unmanaged pages"
        string name
        string platform_summary
        string verified_domain
        int direct_pledge_count
        int delegated_org_pledge_count
        boolean is_claimed
    }

    VOTING_ORGANIZATION {
        uuid id PK
        string name
        string category
        string verified_domain "DNS TXT verified"
        string pinned_announcement
        int subscriber_count
    }

    ISSUE {
        uuid id PK
        uuid author_user_id FK "User who submitted (directly or as admin)"
        uuid candidate_profile_id FK "nullable - if published on behalf of candidate"
        uuid organization_id FK "nullable - if published on behalf of org"
        string slug
        string title "Global in scope"
        int global_popularity_score
        int local_vote_count
        timestamp last_activity_at
    }

    POLICY {
        uuid id PK
        uuid issue_id FK "Tags parent global Issue"
        uuid author_user_id FK "User who submitted (directly or as admin)"
        uuid candidate_profile_id FK "nullable - if published on behalf of candidate"
        uuid organization_id FK "nullable - if published on behalf of org"
        string governance_tier "Regional | Councilor | Mayoral | Provincial | Federal"
        string boundary_url FK "Scoped to OpenNorth boundary"
        string code
        string title
        string summary
        string stance "Optional stance/position metadata"
    }

    POST {
        uuid id PK
        uuid author_user_id FK "User who submitted (directly or as admin)"
        uuid parent_post_id FK "nullable - thread reply (replaces POST_REPLY)"
        uuid candidate_profile_id FK "nullable - target or authoring entity"
        uuid organization_id FK "nullable - target or authoring entity"
        uuid issue_id FK "nullable - target topic"
        uuid policy_id FK "nullable - target policy"
        string boundary_url FK "nullable - auto-assigned OpenNorth boundary"
        string title
        string content
        boolean is_pinned
        int vote_score
        timestamp recent_activity_at
    }
```

## Election Related Entities

```mermaid
erDiagram
    %% ==========================================
    %% PAGE 2: BOUNDARIES, ELECTIONS & PLEDGES
    %% ==========================================

    %% --- Off-Sheet Port Stubs (Defined on Page 1) ---
    P1_USER["[PAGE 1] USER"]
    P1_CANDIDATE_PROFILE["[PAGE 1] CANDIDATE_PROFILE"]
    P1_VOTING_ORGANIZATION["[PAGE 1] VOTING_ORGANIZATION"]
    P1_POLICY["[PAGE 1] POLICY"]
    P1_POST["[PAGE 1] POST"]

    %% --- Subsystem A: OpenNorth Boundaries & Elections ---
    P1_USER }o--|| POSTAL_ZONE : "enters_on_waitlist"
    POSTAL_ZONE }o--o{ BOUNDARY : "resolves_via_opennorth"
    P1_USER ||--o{ USER_BOUNDARY : "belongs_to"
    BOUNDARY ||--o{ USER_BOUNDARY : "tracks_members_and_waitlist"
    BOUNDARY ||--o{ POLLING_SUBDIVISION : "divides_into"
    POLLING_SUBDIVISION ||--|| POLLING_STATION : "assigned_to"

    ELECTION_CYCLE ||--o{ ELECTION_RACE : "includes"
    BOUNDARY ||--o{ ELECTION_RACE : "linked_to_unique_election"
    ELECTION_RACE ||--o{ P1_CANDIDATE_PROFILE : "contested_by"
    ELECTION_RACE ||--o{ CIVIC_EVENT : "schedules"
    BOUNDARY ||--o{ P1_POLICY : "scopes_local_slice"
    ELECTION_RACE ||--o{ P1_POLICY : "debates_at_tier"
    BOUNDARY ||--o{ P1_POST : "auto_assigned_to"

    %% --- Subsystem B: Two-Tier Pledge & Pass-Through Mechanics ---
    P1_USER ||--o{ VOTER_PLEDGE : "casts_max_1_per_race"
    ELECTION_RACE ||--o{ VOTER_PLEDGE : "scopes_voter_pledge"
    P1_CANDIDATE_PROFILE ||--o{ VOTER_PLEDGE : "receives_direct_pledge"
    P1_VOTING_ORGANIZATION ||--o{ VOTER_PLEDGE : "receives_delegated_pledge"

    P1_VOTING_ORGANIZATION ||--o{ ORG_PLEDGE : "casts_max_1_per_race"
    ELECTION_RACE ||--o{ ORG_PLEDGE : "scopes_org_pledge"
    P1_CANDIDATE_PROFILE ||--o{ ORG_PLEDGE : "receives_org_pass_through"

    %% --- Subsystem C: Campaign Records & Signals ---
    P1_CANDIDATE_PROFILE ||--o{ VOTING_RECORD : "has_history"
    P1_VOTING_ORGANIZATION ||--o{ ORG_ENDORSEMENT : "publishes_slate"
    P1_CANDIDATE_PROFILE ||--o{ ORG_ENDORSEMENT : "receives"

    P1_USER ||--o{ LAWN_SIGN_REQUEST : "requests"
    P1_CANDIDATE_PROFILE ||--o{ LAWN_SIGN_REQUEST : "fulfills"

    P1_USER ||--o{ TESTIMONIAL : "writes"
    P1_CANDIDATE_PROFILE ||--o{ TESTIMONIAL : "featured_on"

    P1_POST ||--o{ POST_VOTE : "ranked_by"
    P1_USER ||--o{ POST_VOTE : "upvotes"

    %% --- Secondary Entity Definitions ---
    BOUNDARY {
        string url PK "OpenNorth URL e.g. /boundaries/federal-electoral-districts/35061/"
        string name "e.g. Mississauga-Lakeshore"
        string boundary_set_url "e.g. /boundary-sets/federal-electoral-districts/"
        string boundary_set_name "e.g. Federal electoral district"
        string external_id "e.g. 35061 (nullable)"
        int pending_user_count "Sparse waitlist counter (>0 rendered)"
        timestamp updated_at
    }

    USER_BOUNDARY {
        string user_id FK
        string boundary_url FK
        string boundary_set_url "Denormalized for fast tier/set lookup"
        timestamp confirmed_at
    }

    ELECTION_RACE {
        uuid id PK
        uuid election_cycle_id FK
        string boundary_url FK "Links unique election to OpenNorth boundary"
        string tier "Regional | Councilor | Mayoral | Provincial | Federal"
        string district_name
        date election_date
    }

    VOTER_PLEDGE {
        uuid id PK
        string user_id FK "UNIQUE(user_id, election_race_id)"
        uuid election_race_id FK "Limits voter to 1 pledge per election"
        uuid candidate_profile_id FK "nullable - XOR with organization_id"
        uuid organization_id FK "nullable - XOR with candidate_profile_id"
        timestamp pledged_at
    }

    ORG_PLEDGE {
        uuid id PK
        uuid organization_id FK "UNIQUE(organization_id, election_race_id)"
        uuid election_race_id FK "Limits org to 1 pledge per election"
        uuid candidate_profile_id FK "Required - orgs can only pledge to candidates"
        int passed_through_pledge_count "Count of VOTER_PLEDGEs held by org in this race"
        timestamp pledged_at
    }
```

## Supporting Entities:

```mermaid
erDiagram
    %% ==========================================
    %% PAGE 3: SUBSCRIPTIONS, KARMA, BADGES & FILES
    %% ==========================================

    %% --- Off-Sheet Port Stubs (Defined on Pages 1 & 2) ---
    P1_USER["[PAGE 1] USER"]
    P1_CANDIDATE_PROFILE["[PAGE 1] CANDIDATE_PROFILE"]
    P1_VOTING_ORGANIZATION["[PAGE 1] VOTING_ORGANIZATION"]
    P1_POST["[PAGE 1] POST"]
    P2_ELECTION_RACE["[PAGE 2] ELECTION_RACE"]
    P2_VOTER_PLEDGE["[PAGE 2] VOTER_PLEDGE"]
    P2_POST_VOTE["[PAGE 2] POST_VOTE"]

    %% --- Subsystem A: Subscriptions & Notification Preferences ---
    P1_USER ||--o{ USER_SUBSCRIPTION : "follows"
    P1_CANDIDATE_PROFILE ||--o{ USER_SUBSCRIPTION : "followed_by"
    P1_VOTING_ORGANIZATION ||--o{ USER_SUBSCRIPTION : "followed_by"
    P2_ELECTION_RACE ||--o{ USER_SUBSCRIPTION : "followed_by"
    P1_USER ||--o{ USER_SUBSCRIPTION : "target_user_followed"

    P1_USER ||--|| NOTIFICATION_SETTINGS : "configures"

    %% --- Subsystem B: Karma Tracking & Milestone Badges ---
    P1_USER ||--o{ KARMA_LEDGER : "accrues"
    P1_POST ||--o{ KARMA_LEDGER : "source_post"
    P2_POST_VOTE ||--o{ KARMA_LEDGER : "source_vote"
    P2_VOTER_PLEDGE ||--o{ KARMA_LEDGER : "source_pledge"

    P1_USER ||--o{ USER_BADGE : "earns"
    BADGE_DEFINITION ||--o{ USER_BADGE : "awarded_as"

    %% --- Subsystem C: Uploaded Files & Media ---
    P1_USER ||--o{ FILE : "uploads"
    P1_CANDIDATE_PROFILE ||--o{ FILE : "owns_via_admin"
    P1_VOTING_ORGANIZATION ||--o{ FILE : "owns_via_admin"

    %% --- Page 3 Entity Definitions ---
    USER_SUBSCRIPTION {
        uuid id PK
        string subscriber_user_id FK "User doing the following"
        string target_type "candidate | election | organization | user"
        uuid candidate_profile_id FK "nullable"
        uuid election_race_id FK "nullable"
        uuid organization_id FK "nullable"
        string target_user_id FK "nullable"
        boolean is_muted
        timestamp subscribed_at
    }

    NOTIFICATION_SETTINGS {
        string user_id PK "FK to USER"
        json channel_preferences "Vague placeholder: email, push, in_app, digest_frequency"
        json event_subscriptions "Vague placeholder: replies, race_updates, pledge_shifts, badges"
        timestamp updated_at
    }

    KARMA_LEDGER {
        uuid id PK
        string user_id FK
        int delta "Positive or negative points awarded"
        string reason_code "post_upvoted | official_reply | pledge_cast | verified_profile"
        string source_entity_type "post | post_vote | voter_pledge | system"
        uuid source_entity_id "nullable reference to triggering record"
        timestamp created_at
    }

    BADGE_DEFINITION {
        string slug PK "e.g. first_pledge | civic_contributor | verified_constituent"
        string title
        string description
        string category "participation | reputation | verification | milestone"
        int karma_threshold "nullable - auto-award threshold"
        string icon_url
    }

    USER_BADGE {
        uuid id PK
        string user_id FK
        string badge_slug FK
        boolean is_featured_on_profile
        timestamp awarded_at
    }

    FILE {
        uuid id PK
        string uploaded_by_user_id FK "User who uploaded (directly or as admin)"
        uuid candidate_profile_id FK "nullable - if uploaded for a candidate"
        uuid organization_id FK "nullable - if uploaded for an organization"
        string file_type "avatar | bio_cv | platform_doc | media_clip | disclosure"
        string title
        string mime_type
        string url
        timestamp uploaded_at
    }
```
---

### 2. Sitemap & User Actions

The sitemap below outlines the navigation hierarchy from the Stage 1 Waitlist (3-step registration + OpenNorth boundary disambiguation + live sparse `electionSets` counters) through the 3 core product hubs and role-specific actions for **Voters**, **Candidates**, and **Voting Blocks / Organizations**.

```mermaid
flowchart TD
    subgraph Public["Public & Stage 1 Waitlist"]
        Landing["/ — Waitlist Landing Page (Step 1: Email Capture + Active ElectionSet Counters)"]
        Register["/register — Step 2: Password or Google OAuth + /verify-email"]
        ProfileSetup["/profile — Step 3: Name, Postcode -> OpenNorth Boundary Disambiguation & Role Flags"]
        ElectionSetsCounter["Firestore: Sparse electionSets/{setId} (Maintained on profile save, filtered by count > 0)"]
        Landing --> Register
        Register --> ProfileSetup
        ProfileSetup --> ElectionSetsCounter
    end

    subgraph CoreApp["Core Civic Application (Scoped by Federalist Slice & Postal Code)"]
        direction TB

        subgraph Screen1["1. Election Summary & Issue Feed (/<toronto|ontario|canada>_<year>/summary)"]
            CandidateRow["Top Row: Candidate Summary Cards (Links to /candidates, Key Issues, Org Supports + Voter Counts, Unaffiliated Voters Badge)"]
            IssueActivityFeed["Left Column: Searchable Feed of Issues by Recent Activity & Policies"]
            TopIssuesByVote["Right Column: Simplified Top Issues by Vote (Issue Links & Vote Counts)"]
            OrgGuides["Right Column: Organization & Voter Guides"]
            CandidateQA["Verified Candidate Q&A & Policy Citations"]
        end

        subgraph Screen2["2. Candidate Profiles (/<toronto|ontario|canada>_<year>/candidates)"]
            CandidateCards["Top Row: Candidate Cards (Issue Badges, Org Badges + Unaffiliated Voter# Badge, Your Vote Badge)"]
            CandidateDossier["Zero-Margin Candidate Summary (Tagline CTAs, Files, Voting Record, Media)"]
            TestimonialsDM["Right Column: Peer Voter Testimonials & Direct Messaging"]
        end

        subgraph Screen3["3. Voter Dashboard (/screens/election-center)"]
            CivicCalendar["Top Row: Election Calendar (Weekly Default / Monthly Toggle • Followed Candidate/Org Events & Global Election Dates)"]
            ActiveElections["Your Active Elections Cards (Links to Election Summary + Endorses Badge)"]
            FollowSubscriptions["Followed Issues, Candidates & Organizations + Granular Notification Settings"]
            PollLocator["Interactive Polling Place Map, Hours & Voter ID Guide"]
        end
    end

    subgraph RoleActions["User Group Actions & Workflows"]
        direction TB
        VoterActor["Voter Actions"]
        CandidateActor["Candidate Actions (DNS / ID Verified)"]
        OrgActor["Voting Block / Org Actions (DNS TXT Verified)"]
    end

    ProfileSetup --> Screen1
    ProfileSetup --> Screen2
    ProfileSetup --> Screen3

    %% Voter Actions
    VoterActor -->|"Browse candidate cards, filter issue feed, vote on issues"| IssueActivityFeed
    VoterActor -->|"Navigate from Election Summary to Candidate Profiles"| CandidateCards
    VoterActor -->|"Pledge support, request lawn sign, inspect files & media, write testimonials"| CandidateDossier
    VoterActor -->|"Follow issues, candidates & orgs; configure granular notification settings"| FollowSubscriptions
    VoterActor -->|"View weekly/monthly calendar, check active elections & locate polling station"| CivicCalendar

    %% Candidate Actions
    CandidateActor -->|"Claim unmanaged profile via domain/ID verification"| CandidateDossier
    CandidateActor -->|"Upload candidate files (cv.pdf, resume.pdf), voting record & media"| CandidateDossier
    CandidateActor -->|"Post highlighted Official Candidate Q&A replies on local policies"| CandidateQA
    CandidateActor -->|"Publish campaign events to followers' Election Calendars"| CivicCalendar

    %% Voting Block / Organization Actions
    OrgActor -->|"Verify official domain via DNS TXT record"| OrgGuides
    OrgActor -->|"Publish endorsed candidate slate & voter alignment counts"| CandidateRow
    OrgActor -->|"Pin official announcements & send opt-in subscriber blasts"| OrgGuides
```

## Roadmap

### Near term

- Define the visual system and UX patterns for the waitlist experience
- Create high-fidelity mock screens using fake data
- Stand up Firebase signups and basic analytics

### Mid term

- Design the election data model
- Define geo/polling-location lookup data structures
- Build import and maintenance workflows for municipalities, candidates, and organizations

### Longer term

- Build verification and admin-claim flows
- Add communication and subscription features
- Add moderation, trust, and safety tooling
- Expand candidate, voter, and organization participation features

## Open Questions

- What is the initial geographic scope: one municipality, one province, or all of Canada?
- What data sources will be authoritative for election cycles and polling information?
- What level of moderation will the public forum require at launch?
- Which features are required for the first public beta versus later releases?

## Notes

Further issues will likely emerge downstream as the product, data model, and trust systems mature.
