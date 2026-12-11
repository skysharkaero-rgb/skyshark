# SKY SHARK Digital Operating System — Technical Architecture & Module Design

| | |
|---|---|
| **Client** | SKY SHARK Aero School, Bir Billing, Himachal Pradesh |
| **Prepared by** | Vishu Pratap (vishu@vishu.app) |
| **Document** | Technical Architecture and Working Modules, v1.0 |
| **Date** | December 2026 |
| **Status** | For client review |
| **Related** | Project Proposal and Development Agreement v3 (signed) |

This document answers two questions:

1. **Technical architecture**: which technologies we use, how the database is structured, how login and roles work, where the platform is hosted and deployed, and which third-party services it relies on and what they cost.
2. **Working modules**: how each business module (booking, payments, students, training records, logbooks, scheduling, CRM, WhatsApp and AI, admin analytics) will actually work, including the data it stores, the rules it enforces and how it handles failure.

Every module below is marked with the phase in which it is delivered, so this document lines up with the signed agreement:

| Marker | Meaning |
|---|---|
| **Phase 1** | Included in the Phase 1 core platform (Rs. 1,20,000) |
| **Phase 2** | Included in Phase 2 WhatsApp and CRM automation (Rs. 20,000) |
| **Foundation in Phase 1, module in Phase 3** | The data model, roles and hooks are built and approved in Phase 1. The screens and workflows are a separately scoped later phase, built on top without any rebuild. |

---

## Contents

- [Part 1: Technical Architecture](#part-1-technical-architecture)
  - [1.1 System overview](#11-system-overview)
  - [1.2 Frontend technologies](#12-frontend-technologies)
  - [1.3 Backend technologies](#13-backend-technologies)
  - [1.4 Database architecture and schema](#14-database-architecture-and-schema)
  - [1.5 Authentication and user roles](#15-authentication-and-user-roles)
  - [1.6 Hosting and deployment architecture](#16-hosting-and-deployment-architecture)
  - [1.7 Security, privacy and compliance](#17-security-privacy-and-compliance)
  - [1.8 Reliability, monitoring and backups](#18-reliability-monitoring-and-backups)
  - [1.9 Third-party APIs and recurring costs](#19-third-party-apis-and-recurring-costs)
- [Part 2: Working Modules](#part-2-working-modules)
  - [2.1 Tandem booking and availability](#21-tandem-booking-and-availability)
  - [2.2 Online payments and booking confirmation](#22-online-payments-and-booking-confirmation)
  - [2.3 Student registration and course management](#23-student-registration-and-course-management)
  - [2.4 P1, P2, P3, P4, XC and SIV training records](#24-p1-p2-p3-p4-xc-and-siv-training-records)
  - [2.5 Student flight logbook and instructor verification](#25-student-flight-logbook-and-instructor-verification)
  - [2.6 Instructor scheduling](#26-instructor-scheduling)
  - [2.7 CRM and lead tracking](#27-crm-and-lead-tracking)
  - [2.8 WhatsApp integration and AI automation](#28-whatsapp-integration-and-ai-automation)
  - [2.9 Admin dashboard and business analytics](#29-admin-dashboard-and-business-analytics)
- [Part 3: Delivery, Quality and Handover](#part-3-delivery-quality-and-handover)

---

# Part 1: Technical Architecture

## 1.1 System overview

SKY SHARK runs as **one platform**: one codebase, one database, one login system and one admin panel. The website, booking engine, student portal, CRM, AI assistants and WhatsApp layer are modules of that platform rather than separate products stitched together. A lead from Instagram, a tandem booking, a P1 student's attendance and a WhatsApp conversation all point at the same person record.

```mermaid
flowchart TB
    subgraph Users
        V[Visitors and guests<br/>India and abroad]
        S[Students]
        T[Staff, instructors,<br/>managers, owner]
        W[WhatsApp users]
    end

    subgraph GCP["Google Cloud (SKY SHARK account, Mumbai region)"]
        CDN[Cloud CDN<br/>images and video]
        WEB[Web application<br/>Next.js on Cloud Run<br/>website, portal, admin, API]
        WRK[Worker service<br/>Node.js on Cloud Run<br/>jobs, events, messaging, AI]
        SCH[Cloud Scheduler]
        SEC[Secret Manager]
        BKP[(Backup bucket<br/>Cloud Storage)]
    end

    subgraph Supabase["Supabase (SKY SHARK account, Mumbai region)"]
        DB[(PostgreSQL<br/>Row-Level Security<br/>pgvector)]
        AUTH[Auth]
        STO[Storage<br/>documents, media]
        RT[Realtime]
    end

    subgraph External["Third-party services"]
        RZP[Razorpay]
        RES[Resend email]
        LLM[AI model provider<br/>Anthropic Claude]
        GW[Google Weather and Maps]
        META[Meta: WhatsApp Cloud API,<br/>Instagram and Facebook lead ads]
        GADS[Google Ads lead forms]
        GA[GA4 and Search Console]
    end

    V --> CDN --> WEB
    S --> WEB
    T --> WEB
    W <--> META
    WEB <--> DB
    WEB <--> AUTH
    WEB <--> STO
    WEB <--> RT
    WRK <--> DB
    SCH -->|signed, scheduled calls| WRK
    WEB --> SEC
    WRK --> SEC
    RZP -->|signed webhooks| WEB
    META -->|signed webhooks| WEB
    GADS -->|webhook| WEB
    WEB --> RZP
    WRK --> RES
    WRK --> LLM
    WEB --> LLM
    WRK --> GW
    WRK --> META
    WRK --> BKP
    WEB --> GA
```

### Architecture principles

| Principle | What it means in practice |
|---|---|
| **One source of truth** | Every surface reads and writes the same PostgreSQL database. There is no copying data between a website, a separate CRM and a separate booking tool. |
| **Modular domains** | Booking, Courses, CRM, Weather, CMS, Payments, Messaging and AI are separate modules, each with its own tables, business logic, API routes and permissions. A change in one does not break another. |
| **Event-driven** | Important moments ("booking confirmed", "lead created", "weather hold", "student enrolled") are recorded as events. Email, WhatsApp, AI summaries and future modules subscribe to these events instead of being hard-wired into the booking or CRM code. |
| **Security at the database** | Access rules are enforced inside the database (Row-Level Security), not only in the interface. A bug in a screen cannot leak another student's documents. |
| **Additive growth** | New modules (logbooks, equipment, finance, multi-location) add new tables that link to existing ones. Existing tables are not reshaped, so nothing already delivered has to be rebuilt. |
| **Client ownership** | Every account (GitHub, Google Cloud, Supabase, Razorpay, Meta, AI provider, email, domain) is created in SKY SHARK's name. Nothing depends on the developer's personal accounts. |
| **Replaceable vendors** | The AI model, email provider and WhatsApp provider sit behind internal interfaces, so any of them can be swapped without touching business logic. |

### Code organisation

The source code is a single repository (a "monorepo") in SKY SHARK's GitHub organisation:

```
skyshark/
├── apps/
│   ├── web/                 Next.js app: public website, student portal, admin, API, webhooks
│   └── worker/              Node.js service: scheduled jobs, event processing, email, WhatsApp, AI jobs
├── packages/
│   ├── core/                Business logic per domain (booking, courses, crm, weather, cms, payments, messaging)
│   ├── db/                  Typed database client and generated database types
│   ├── ai/                  AI provider interface, retrieval, tool registry, guardrails, usage limits
│   ├── integrations/        Razorpay, Resend, Google Weather/Maps, Meta (WhatsApp, lead ads), Google Ads
│   └── config/              Shared TypeScript, lint and formatting configuration
├── supabase/
│   ├── migrations/          Versioned, reviewed database changes (the only way the schema changes)
│   └── seed.sql             Roles, permissions and demo data for local and staging environments
├── infra/                   Dockerfiles, Cloud Build pipeline, Cloud Scheduler job definitions
└── docs/                    Architecture, data model, API reference, runbook, admin and AI guides
```

The web app and the worker share the same business logic from `packages/core`, so a rule such as "a booking cannot exceed slot capacity" is written once and applies everywhere. That includes a future mobile app.

---

## 1.2 Frontend technologies

| Concern | Technology | Why |
|---|---|---|
| Framework | **Next.js 16 (App Router)** with **React 19** | Server-rendered pages for SEO and speed, plus rich interactive portals and admin in the same app. |
| Language | **TypeScript** (strict mode) | Errors are caught before release; database types are generated, so the interface and database cannot silently drift apart. |
| Styling | **Tailwind CSS 4** | Consistent design system, small CSS bundles, fast iteration on the cinematic design. |
| Animation | **Motion** (formerly Framer Motion) | Smooth, cinematic scroll and page transitions that respect the visitor's "reduce motion" setting. |
| UI components | **Radix UI primitives** (via shadcn/ui) | Accessible dialogs, menus, date pickers and tables for the admin and portal. |
| Forms and validation | **React Hook Form** + **Zod** | The same validation rules run in the browser and on the server. |
| Data tables and charts | **TanStack Table**, **Recharts** | Filterable, sortable admin lists and dashboard charts. |
| Media | Next.js Image optimisation, AVIF/WebP, adaptive video (HLS) via Cloud CDN | A cinematic site that still loads fast on mobile networks in the hills. |
| Languages | English and Hindi using locale-prefixed URLs (`/en/...`, `/hi/...`) with `hreflang` | Proper bilingual SEO; the structure is ready for more languages later. |
| Voice | Browser Web Speech API (speech recognition and speech synthesis) | Voice input and spoken replies for the internal assistant on Chrome desktop and Android, with no per-minute fee. |
| Analytics | Google Analytics 4 with consent handling, Search Console | Traffic, conversions and search performance. |

### Application surfaces

| Surface | URL area | Rendering approach |
|---|---|---|
| Public website (bilingual) | `/en/...`, `/hi/...` | Static and incrementally regenerated pages, refreshed automatically when the CMS publishes. Fastest possible load and best SEO. |
| Booking journey | `/en/book/...` | Server-rendered with live availability. Checkout is interactive. |
| Student portal | `/portal/...` | Authenticated and server-rendered. Shows only the student's own records. |
| Admin and CMS | `/admin/...` | Authenticated with role-based navigation and live updates (Realtime) for bookings, leads and the inbox. |
| AI chat widget | Embedded site-wide | Streams answers as they are generated. |
| Internal API | `/api/v1/...` | Versioned JSON API, documented with OpenAPI, so a future mobile app reuses the same backend. |
| Webhooks | `/api/webhooks/...` | Razorpay, Meta (WhatsApp and lead ads) and Google Ads, all signature-verified. |

### Performance targets (production, mobile)

| Metric | Target |
|---|---|
| Largest Contentful Paint (Core Web Vitals) | under 2.5 s on 4G |
| Interaction to Next Paint | under 200 ms |
| Cumulative Layout Shift | under 0.1 |
| Lighthouse SEO / Accessibility | 95+ / 90+ |

---

## 1.3 Backend technologies

| Concern | Technology | Role |
|---|---|---|
| Request/response backend | **Next.js server actions and route handlers** (Node.js runtime) | Booking checkout, forms, admin actions, the internal API and webhooks. Runs in the same deployable unit as the website, which keeps operations simple. |
| Background worker | **Node.js 22 + Fastify** service on Cloud Run | Work that must not slow down a visitor: processing events, sending email and WhatsApp, refreshing weather, generating availability, reminders, AI summaries, knowledge-base indexing and backups. |
| Scheduling | **Google Cloud Scheduler** | Triggers worker jobs (for example weather every 30 minutes, reminders hourly, the daily summary at 7:00 IST). Every call is authenticated with a Google-signed identity token. |
| Business logic | `packages/core` domain services | Pure TypeScript per domain, unit-tested and shared by web and worker. |
| Integrity-critical operations | **PostgreSQL functions** (transactions with row locks) | Slot holds, booking confirmation and capacity checks run inside the database, so double-booking is impossible even under simultaneous checkouts. |
| Validation | **Zod** schemas | Every input (forms, API, webhooks) is validated before it touches the database. |
| Event system | **Transactional outbox** table in PostgreSQL | An event is written in the same transaction as the change it describes, so it is never lost. The worker claims events and delivers them to subscribers with retries. |
| AI layer | `packages/ai`: provider interface, retrieval (RAG) on pgvector, permission-aware tool registry, guardrails, token budgets | Customer assistant, internal assistant, summaries and follow-up drafts. |
| Email | **Resend** with React Email templates | Bilingual transactional email: confirmations, receipts, reminders, summaries. |

### How the event system works

```mermaid
sequenceDiagram
    participant Web as Web app
    participant DB as PostgreSQL
    participant Sch as Cloud Scheduler
    participant Wrk as Worker
    participant Sub as Subscribers (email, WhatsApp, CRM, AI)

    Web->>DB: One transaction: confirm booking + insert event booking.confirmed
    Sch->>Wrk: every minute: process events
    Wrk->>DB: claim_events() (row lock, lease, skip locked)
    Wrk->>Sub: dispatch to each subscriber
    alt success
        Wrk->>DB: mark event processed
    else failure
        Wrk->>DB: record error, retry later with back-off (up to 10 attempts)
    end
```

- **No lost messages:** if the email provider is down, the event stays in the outbox and is retried. It is not silently dropped.
- **Exactly-once effects:** each subscriber records what it has already done for an event (idempotency keys), so a retry never sends a duplicate confirmation.
- **Extensible:** a future module (for example equipment allocation) subscribes to `slot.flown` without touching the booking code.

Core events delivered in Phase 1: `lead.created`, `lead.stage_changed`, `booking.created`, `booking.confirmed`, `booking.cancelled`, `booking.rescheduled`, `payment.captured`, `payment.failed`, `refund.processed`, `weather.hold_applied`, `ops.decision_recorded`, `application.submitted`, `application.approved`, `enrollment.created`, `attendance.recorded`, `certificate.issued`.

---

## 1.4 Database architecture and schema

**Engine:** Supabase-managed **PostgreSQL** (Mumbai region), with these extensions:

| Extension / feature | Use |
|---|---|
| Row-Level Security (RLS) | Enabled on **every** table. Access rules live in the database. |
| `pgvector` | Semantic search over the AI knowledge base. |
| `pg_trgm` | Fast fuzzy search for names, phones and emails in the CRM. |
| `citext` | Case-insensitive email matching to avoid duplicate people. |
| Supabase Storage | Private buckets for identity documents, waivers and certificates (short-lived signed URLs only); public bucket for website media. |
| Supabase Realtime | Live admin updates: new bookings, new leads, WhatsApp inbox. |

### Schema conventions

| Convention | Detail |
|---|---|
| Primary keys | UUIDs (safe to expose in links, mergeable across locations). |
| Money | Stored as **integer minor units** (paise) with a currency code. No rounding errors. INR is primary, with USD display for international visitors. |
| Time | `timestamptz` (stored in UTC) with each location's time zone (`Asia/Kolkata` for Bir). |
| Bilingual content | `localized_text` JSON type, e.g. `{"en": "Tandem Flight", "hi": "टैंडम उड़ान"}`. English is required; Hindi and future languages are optional per field. |
| Multi-location | A `location_id` on every operational record (packages, slots, batches, weather points, decisions, leads). |
| Audit columns | `created_at` and `updated_at` on every table, plus an append-only, **hash-chained audit log** for important actions (editing or deleting an audit entry is blocked and detectable). |
| Schema changes | Only through versioned migration files, reviewed and tested on staging before production. |

### Schema by domain

The full entity-relationship diagram is delivered and approved in Milestone 1 (`docs/DATA_MODEL.md`). The tables below are the agreed baseline.

**Foundation (shared by all modules)**

| Table | Purpose |
|---|---|
| `locations` | Operating sites (Bir Billing today; more later), with time zone and currency. |
| `profiles` | One row per login account (linked to Supabase Auth). |
| `people` | Every person SKY SHARK holds a record for: guest, lead, student, pilot, instructor, staff. One person can hold several roles. |
| `roles`, `permissions`, `role_permissions`, `memberships` | Data-driven access control, optionally scoped per location. |
| `settings` | Configurable policies and feature switches (cancellation rules, AI on/off, automation on/off). |
| `audit_log` | Append-only, tamper-evident log of administrative, system and AI actions. |
| `domain_events` | Transactional outbox driving notifications and automation. |

**CMS and website**

| Table | Purpose |
|---|---|
| `pages`, `page_sections` | Bilingual pages built from reusable sections, with draft, preview, scheduled and published states. |
| `posts`, `post_categories` | Blog. |
| `faqs`, `testimonials`, `gallery_items`, `banners` | Content blocks. |
| `founder_profile`, `press_mentions` | Founder branding section. |
| `stay_and_travel_items` | Accommodation, transport and directions guidance (information and enquiry only). |
| `media_assets` | Uploaded images and video with alt text (both languages) and dimensions. |
| `seo_meta` | Per-page title, description, social image, slug and structured data. |

**Booking and payments**

| Table | Purpose |
|---|---|
| `tandem_packages`, `package_addons` | Products (e.g. Classic, Long-duration, Acro) and add-ons (GoPro video, pickup). |
| `price_rules` | Seasonal and date-range pricing per package. |
| `slot_templates` | Recurring daily schedule (e.g. 09:00, 10:30, 12:00 with capacity per slot). |
| `slots` | Concrete bookable time slots generated from templates, with capacity and status (open, weather hold, closed). |
| `blackout_dates` | Days or periods with no bookings. |
| `slot_holds` | Temporary seat reservations during checkout (expire after 10 minutes). |
| `bookings` | Booking header: person, package, slot, passenger count, status, totals, amount paid, balance due, source and attribution. |
| `booking_passengers` | Per-flyer details (name, age, weight band, emergency contact). |
| `waiver_acceptances` | Which waiver version was accepted, by whom, when, from which IP and device. |
| `payments` | Every payment (Razorpay or manual cash/UPI at venue) against a booking or course enrolment. |
| `refunds` | Refund requests, approvals, Razorpay refund IDs and status. |
| `cancellation_policies` | Configurable refund percentages by notice period. |
| `webhook_events` | Raw incoming webhooks stored by provider event ID (idempotency and audit). |

**Weather and flight operations**

| Table | Purpose |
|---|---|
| `weather_points` | Configured take-off (Billing) and landing (Bir) coordinates. |
| `weather_snapshots` | Forecast data per point and fetch time (wind speed/direction, gusts, temperature, cloud, precipitation, visibility). |
| `ops_decisions` | Go / Caution / No-go per day or slot, with notes, who decided and when. Decisions are never made by software. |
| `weather_holds` | Holds applied to slots, which trigger reschedule and refund communication. |

**Students and courses**

| Table | Purpose |
|---|---|
| `courses` | P1, P2, P3, P4, XC, SIV: duration, prerequisites, fees, description (bilingual). |
| `syllabus_items` | Ordered checklist of skills and theory per course (ground handling, forward launch, top landing and so on). |
| `batches` | Scheduled run of a course: dates, capacity, location, lead instructor. |
| `applications` | Online admission applications with answers and status. |
| `person_documents` | Uploaded ID, medical declaration and photos (private storage, never sent to AI). |
| `enrollments` | A student in a batch: status, fee, amount paid, certificate status. |
| `training_sessions` | Individual ground or flight sessions within a batch, linked to the weather decision for that session. |
| `attendance` | Present, absent, late or weather-cancelled per session per student. |
| `progress_records` | Status of each syllabus item per student (not started, in progress, competent), with instructor notes and sign-off. |
| `certificates` | Issued certificates with number, issue date and PDF. |

**CRM**

| Table | Purpose |
|---|---|
| `leads` | Enquiry: person, interest (tandem, course, accommodation, general), stage, source, UTM/campaign data, assignee, rating (hot/warm/cold), conversion links. |
| `lead_activities` | Timeline: notes, calls, emails, WhatsApp messages, stage changes, AI summaries. |
| `tasks` | Follow-ups and reminders, assigned and due-dated, optionally created by AI (always staff-approved). |
| `lead_sources`, `tags` | Configurable sources and tags. |

**AI**

| Table | Purpose |
|---|---|
| `kb_documents`, `kb_chunks` | Approved knowledge-base content and its vector embeddings for retrieval. |
| `ai_conversations`, `ai_messages` | Every chat (website, admin, WhatsApp) with tool calls, tokens and feedback. |
| `ai_usage_daily` | Token and cost roll-up per feature per day, used for budgets and limits. |

**Messaging (Phase 2)**

| Table | Purpose |
|---|---|
| `channels` | Connected WhatsApp numbers (and future channels). |
| `conversations`, `messages` | Inbox threads and messages with delivery status (sent, delivered, read, failed). |
| `message_templates` | Meta-approved templates with variables and category. |
| `consents` | Opt-in and opt-out records with source and timestamp. |
| `automation_rules`, `automation_runs` | Follow-up sequences and their execution log. |

**Future modules: data model designed and approved in Phase 1, built in later phases**

| Table | Module |
|---|---|
| `flights`, `flight_verifications` | Digital flight logbook (Phase 3) |
| `qualifications`, `instructor_availability`, `duty_assignments` | Pilot and instructor management (Phase 3) |
| `equipment`, `inspections`, `maintenance_records`, `equipment_allocations` | Equipment and safety (Phase 4) |
| `expenses`, `vendors`, `ledger_entries` | Finance (Phase 4) |

### Core entity relationships

```mermaid
erDiagram
    LOCATIONS ||--o{ SLOTS : hosts
    LOCATIONS ||--o{ BATCHES : hosts
    LOCATIONS ||--o{ WEATHER_POINTS : has
    PEOPLE ||--o{ LEADS : "enquires as"
    PEOPLE ||--o{ BOOKINGS : makes
    PEOPLE ||--o{ ENROLLMENTS : "studies as"
    PEOPLE ||--o{ FLIGHTS : "logs (Phase 3)"
    PROFILES ||--o| PEOPLE : "logs in as"
    PROFILES ||--o{ MEMBERSHIPS : has
    ROLES ||--o{ MEMBERSHIPS : grants
    TANDEM_PACKAGES ||--o{ BOOKINGS : "booked as"
    SLOTS ||--o{ BOOKINGS : contains
    SLOTS ||--o{ SLOT_HOLDS : reserves
    BOOKINGS ||--o{ BOOKING_PASSENGERS : includes
    BOOKINGS ||--o{ PAYMENTS : "paid by"
    BOOKINGS ||--o{ WAIVER_ACCEPTANCES : requires
    COURSES ||--o{ SYLLABUS_ITEMS : defines
    COURSES ||--o{ BATCHES : "runs as"
    BATCHES ||--o{ ENROLLMENTS : contains
    BATCHES ||--o{ TRAINING_SESSIONS : schedules
    ENROLLMENTS ||--o{ ATTENDANCE : records
    ENROLLMENTS ||--o{ PROGRESS_RECORDS : tracks
    ENROLLMENTS ||--o{ PAYMENTS : "paid by"
    SYLLABUS_ITEMS ||--o{ PROGRESS_RECORDS : "assessed in"
    TRAINING_SESSIONS ||--o{ FLIGHTS : "produces (Phase 3)"
    OPS_DECISIONS }o--|| SLOTS : "applies to"
    OPS_DECISIONS }o--|| TRAINING_SESSIONS : "applies to"
    LEADS ||--o{ LEAD_ACTIVITIES : has
    LEADS ||--o{ TASKS : has
    LEADS |o--o| BOOKINGS : "converts to"
    LEADS |o--o| ENROLLMENTS : "converts to"
```

---

## 1.5 Authentication and user roles

**Provider:** Supabase Auth (industry-standard JWT sessions in secure, HTTP-only cookies).

| User type | How they sign in | Security |
|---|---|---|
| Owner, Manager | Email + password, **mandatory two-factor authentication (TOTP app)** | Session timeout, new-device email alert, every action audited |
| Staff, Instructor | Email + password; two-factor recommended and can be enforced | Role-limited navigation and data |
| Student | Email one-time code or magic link; Google sign-in optional | Sees only their own records |
| Tandem guest | **No account needed.** A secure, unguessable "manage booking" link is emailed (and sent on WhatsApp in Phase 2) | Link is single-booking scoped, revocable and expires after the flight date |

Passwords are never stored by the platform in readable form (Supabase uses bcrypt). Login endpoints are rate-limited, and public forms are protected by Cloudflare Turnstile (a privacy-friendly CAPTCHA).

### Roles

Roles and permissions are **rows in the database, not hard-coded**. New roles are added in configuration.

| Role | Typical person | Summary |
|---|---|---|
| **Owner** | Founder | Everything, including staff management, settings, refunds, AI controls and audit log |
| **Manager** | Operations manager | Bookings, students, CRM, weather decisions, reports, refunds (configurable) |
| **Staff** | Sales and front desk | Leads, bookings, manual payments, the inbox; no settings, no refunds, no financial reports by default |
| **Instructor** | Tandem pilots and course instructors | Their sessions, attendance, student progress and sign-offs, weather notes |
| **Student** | Enrolled trainees | Own profile, schedule, progress, attendance, payments, certificates |
| *Future:* Pilot, Accountant, Location Manager | | Added in configuration when the related module launches |

### Permission matrix (default, editable by Owner)

| Permission | Owner | Manager | Staff | Instructor | Student |
|---|:-:|:-:|:-:|:-:|:-:|
| Edit website content (CMS) | ✓ | ✓ | | | |
| View bookings | ✓ | ✓ | ✓ | Own sessions | Own |
| Create / modify bookings | ✓ | ✓ | ✓ | | |
| Issue refunds | ✓ | ✓ | | | |
| Record Go / Caution / No-go | ✓ | ✓ | | ✓ | |
| Manage courses and batches | ✓ | ✓ | | | |
| Approve applications | ✓ | ✓ | | | |
| Record attendance and progress | ✓ | ✓ | | ✓ | |
| View student documents | ✓ | ✓ | | Assigned students | Own |
| CRM: view and work leads | ✓ | ✓ | ✓ | | |
| Revenue and financial reports | ✓ | ✓ | | | |
| Internal AI assistant | ✓ | ✓ | ✓ (limited tools) | ✓ (limited tools) | |
| AI and automation settings | ✓ | | | | |
| Staff and role management | ✓ | | | | |
| Audit log | ✓ | | | | |

### How permissions are enforced (three layers)

1. **Interface:** menus and buttons appear only if the user has the permission.
2. **Server:** every server action and API route checks the permission before acting.
3. **Database:** Row-Level Security policies call `has_permission()` on every query. Even if layers 1 and 2 had a bug, the database refuses to return data the user is not allowed to see.

The **AI assistants use the same permission system**: the internal assistant runs tools as the signed-in user, so a Staff member cannot ask it for revenue figures they cannot see in the dashboard.

---

## 1.6 Hosting and deployment architecture

| Component | Service | Region | Notes |
|---|---|---|---|
| Web application | Google Cloud Run | `asia-south1` (Mumbai) | Container, autoscaling 1 to N instances; one warm instance avoids cold starts |
| Worker service | Google Cloud Run | `asia-south1` | Private (not publicly reachable); invoked by Scheduler and the web app with signed identity tokens |
| Scheduled jobs | Google Cloud Scheduler | `asia-south1` | Weather refresh, reminders, slot generation, event processing, daily summary, backups |
| Database, auth, storage | Supabase (Pro plan recommended from launch) | `ap-south-1` (Mumbai) | Data stays in India, close to users and the app |
| Media delivery | Cloud Storage + Cloud CDN | Global edge | Cinematic video and imagery |
| Secrets | Google Secret Manager | | API keys never in code or in the repository |
| Container registry | Artifact Registry | `asia-south1` | |
| CI/CD | GitHub (SKY SHARK organisation) + Google Cloud Build | | |
| DNS and edge | Cloudflare (free plan) or registrar DNS | | DNS, TLS, basic DDoS protection |

### Environments

| Environment | Purpose | Data |
|---|---|---|
| **Local** | Developer machines | Local Supabase with demo seed data |
| **Staging** | Client review and acceptance testing (shared from Week 1) | Separate Supabase project; Razorpay and WhatsApp in **test mode** |
| **Production** | Live business | Live keys; deployments only after staging approval |

### Deployment pipeline

```mermaid
flowchart LR
    PR[Pull request] --> CI[Automated checks<br/>type-check, lint, unit tests,<br/>migration dry-run]
    CI --> REV[Code review]
    REV --> MAIN[Merge to main]
    MAIN --> STG[Auto-deploy to staging<br/>migrations + containers]
    STG --> E2E[End-to-end tests<br/>booking, payment, login]
    E2E --> TAG[Release tag]
    TAG --> PROD[Deploy to production<br/>one command, approved]
    PROD --> SMK[Smoke tests and health checks]
    SMK -->|failure| RB[Instant rollback to<br/>previous Cloud Run revision]
```

- **Zero-downtime releases:** Cloud Run shifts traffic to the new revision only once it passes health checks.
- **One-command rollback:** every release is a revision that can be restored in seconds.
- **Safe database changes:** migrations are additive and backward-compatible, so the previous app version keeps working during deployment.
- **Reproducible:** the deployment guide lets any competent developer deploy using only SKY SHARK's accounts. This is verified by the independence test at handover.

---

## 1.7 Security, privacy and compliance

| Area | Measures |
|---|---|
| **Data protection law** | Designed for India's **Digital Personal Data Protection Act, 2023**: clear consent text on forms, purpose-limited processing, data export and deletion on request, breach notification process. SKY SHARK is the Data Fiduciary; the platform supports its obligations. |
| **Encryption** | TLS 1.2+ everywhere in transit; AES-256 encryption at rest (Supabase and Google Cloud). |
| **Sensitive documents** | ID proofs, medical declarations and waivers live in **private** storage, are served only through short-lived signed URLs, and are **never sent to the AI model**. |
| **Payments** | Card and UPI details are handled entirely by Razorpay (PCI-DSS compliant). The platform never sees or stores card numbers. |
| **Webhooks** | Every incoming webhook (Razorpay, Meta, Google) is signature-verified and stored by event ID to reject replays and duplicates. |
| **Application security** | Input validation on every endpoint, parameterised queries, strict Content Security Policy, secure cookies, CSRF protection on server actions, rate limiting on login, chat, forms and API. |
| **Bots and spam** | Cloudflare Turnstile on public forms and chat; per-IP and per-session AI rate limits. |
| **Secrets** | Google Secret Manager; least-privilege service accounts; rotated at handover. |
| **Access** | Two-factor authentication for Owner and Manager; delegated, revocable developer access; complete audit log. |
| **Dependencies** | Automated vulnerability alerts (GitHub Dependabot) and monthly dependency review during support periods. |
| **Payment Aggregator rules** | Refunds go back to the original payment method via Razorpay; there is no manual handling of payment credentials. |

---

## 1.8 Reliability, monitoring and backups

| Area | Implementation |
|---|---|
| **Error tracking** | Sentry for web and worker, with alerts for new errors and payment or webhook failures. |
| **Uptime** | Google Cloud Monitoring uptime checks on the website, booking page and API health endpoint, with email and WhatsApp alerts. |
| **Logs** | Structured logs in Cloud Logging with request IDs, retained 30 days. |
| **Business alerts** | Alerts for: webhook signature failures, payment captured without a confirmed booking, event queue backlog, AI budget at 80% and 100%, failed scheduled jobs. |
| **Backups** | Supabase daily backups (7-day retention on Pro), optional point-in-time recovery, **plus** a nightly encrypted database export and storage sync to a SKY SHARK-owned Cloud Storage bucket (30-day retention, then archive). |
| **Restore drills** | A full restore is demonstrated before production launch and is part of the handover independence test. |
| **Targets** | 99.9% monthly availability for the web app. Recovery point objective: 24 hours (minutes with point-in-time recovery). Recovery time objective: 4 hours. |

---

## 1.9 Third-party APIs and recurring costs

All services are subscribed **directly by SKY SHARK** in its own name, so SKY SHARK controls billing, limits and cancellation. Costs are **indicative planning figures** at modest early traffic. Provider prices change, so each will be confirmed against the provider's live pricing page during account setup at kickoff.

| Service | What it does | Billing model | Indicative monthly cost |
|---|---|---|---|
| **Google Cloud** (Cloud Run, Scheduler, Storage, CDN, Logging, Secret Manager) | Hosting the web app and worker, media delivery | Usage-based, with a free tier | Rs. 800 – 3,000 |
| **Supabase** | Database, auth, storage, vector search, backups | Free tier for development; **Pro plan (about USD 25/month) recommended from launch**; point-in-time recovery is a paid add-on | Rs. 2,100 – 2,500 on Pro (higher with add-ons) |
| **AI model provider** (Anthropic Claude; embeddings via an embedding provider) | Customer chat, internal assistant, summaries, knowledge-base indexing | Per token, capped by the platform's monthly budget | Rs. 2,000 – 8,000 at a few hundred chats/month plus daily staff use |
| **Razorpay** | Online payments and refunds | Per transaction, typically around 2% on domestic methods and higher on international cards, plus GST on the fee; no monthly fee on the standard plan | Varies with revenue (e.g. about Rs. 2,000 per Rs. 1,00,000 collected online) |
| **Resend** (transactional email) | Confirmations, receipts, reminders, summaries | Free up to 3,000 emails/month; paid plan from about USD 20/month | Rs. 0 – 1,700 |
| **Google Weather API** | Forecasts for take-off and landing points | Usage-based with a monthly free allowance | Rs. 0 – 500 at a 30-minute refresh for 2–3 points |
| **Google Maps Platform** | Location map and directions on the website | Usage-based with monthly free usage per product | Rs. 0 – 500 |
| **WhatsApp Business Platform** (Meta Cloud API) — Phase 2 | Notifications, follow-ups, inbox, AI on WhatsApp | Meta charges **per delivered template message** by category (marketing, utility, authentication) and recipient country. Replies inside the 24-hour customer-service window are free. Using Meta's Cloud API directly avoids an extra provider fee. | Depends on volume; estimated once message volumes are known |
| **Sentry** (error tracking) | Error monitoring | Free developer tier is sufficient initially | Rs. 0 |
| **Cloudflare** | DNS, TLS, Turnstile anti-spam | Free plan | Rs. 0 |
| **Google Analytics 4, Search Console** | Analytics and SEO | Free | Rs. 0 |
| **Domain** | skyshark website domain | Annual | Rs. 800 – 1,500 per year |

**Expected total at launch (excluding Razorpay fees and WhatsApp):** about **Rs. 5,000 – 14,000 per month**. That is infrastructure of about Rs. 1,500 – 6,000 plus AI of about Rs. 2,000 – 8,000, in line with the ranges in the signed proposal.

**Cost controls built into the platform:**
- A monthly AI token budget, per-feature limits, per-visitor rate limits and an **instant AI kill switch** in admin.
- AI usage dashboard showing tokens and estimated cost per day and per feature.
- Weather refresh frequency and media quality are configurable.
- Budget alerts set on the Google Cloud billing account.

---

# Part 2: Working Modules

Each module below describes the user journey, the data involved, the business rules, how failures are handled and how it will be tested at acceptance.

## 2.1 Tandem booking and availability

**Phase 1 (Milestone 2)**

### What the guest experiences

1. Chooses a package (e.g. Classic 15–20 min, Long-duration, Acro) and sees prices in INR (USD shown for international visitors).
2. Picks a date on a live calendar. Sold-out, blacked-out and weather-held dates are shown clearly.
3. Picks a time slot showing remaining seats, and the number of flyers.
4. Adds optional extras (GoPro video, pickup).
5. Enters details per flyer (name, age, weight band, emergency contact) and accepts the digital waiver and declaration.
6. Pays in full or pays an advance (Section 2.2).
7. Receives a confirmation email with booking code, reporting time and place, what to bring, and a secure "manage booking" link.

### How availability works

```mermaid
flowchart LR
    T[Slot templates<br/>e.g. 09:00, 10:30, 12:00<br/>capacity = pilots x 1] --> G[Worker generates slots<br/>90 days ahead, nightly]
    B[Blackout dates] --> G
    G --> S[(Slots)]
    S --> A[Availability = capacity<br/>− confirmed seats<br/>− active holds]
    W[Weather hold] --> S
    A --> C[Live calendar]
```

- **Slot templates** define the daily schedule per season (summer and winter timings differ) and capacity per slot (normally the number of tandem pilots on duty).
- The worker **generates concrete slots** 90 days ahead, skipping blackout dates. Staff can override any slot's capacity, close it or add extra slots.
- **Availability** is calculated in the database as capacity minus confirmed passengers minus active checkout holds.

### Preventing double-booking (the key technical guarantee)

When a guest starts checkout, the platform calls the database function `hold_slot()`, which:

1. **Locks the slot row** (`SELECT … FOR UPDATE`), so simultaneous checkouts for the same slot queue up rather than race.
2. Rejects the hold if the slot is closed, in the past, on a blackout date or under a weather hold.
3. Counts confirmed seats plus other guests' unexpired holds; if the new hold would exceed capacity, it returns "slot full" and the guest is offered the nearest alternatives.
4. Otherwise it creates a **10-minute hold** and the guest proceeds to payment.

Holds expire automatically if payment is not completed. **Acceptance test:** two browsers check out the last seat at the same moment, and exactly one succeeds.

### Pricing rules

- Base price per package, overridden by **seasonal price rules** (date ranges, weekends, festival peaks).
- Add-ons priced per booking or per flyer.
- Price is **locked at checkout** and stored on the booking, so later price changes do not affect existing bookings.
- Group size limits and minimum and maximum flyer age and weight are configurable per package.

### Booking lifecycle

```mermaid
stateDiagram-v2
    [*] --> Pending: checkout started (seat held)
    Pending --> Confirmed: payment captured
    Pending --> Expired: hold timed out / payment failed
    Confirmed --> Rescheduled: guest or staff moves slot
    Rescheduled --> Confirmed
    Confirmed --> Cancelled: guest / staff / weather
    Confirmed --> Completed: flown
    Confirmed --> NoShow: guest did not arrive
    Cancelled --> Refunded: refund processed
    Completed --> [*]
```

### Rescheduling, cancellation and staff bookings

- **Guest self-service** through the secure link: reschedule to any available slot (subject to the policy notice period) or request cancellation.
- **Cancellation policy** is configurable (for example 100% refund at 72+ hours, 50% at 24–72 hours, none under 24 hours, always full refund or free reschedule for weather cancellations). The refund amount is calculated automatically; staff approve it.
- **Staff-created bookings** for walk-ins and phone bookings, with payment recorded as cash, UPI at the venue or a Razorpay payment link.
- **Weather holds** (Section 2.2 and Weather): a manager marks slots "No-go", affected bookings are flagged and guests receive reschedule or refund options automatically.

---

## 2.2 Online payments and booking confirmation

**Phase 1 (Milestone 2)** using **Razorpay** (UPI, cards, net banking, wallets; international cards where enabled on SKY SHARK's Razorpay account).

### Payment flow

```mermaid
sequenceDiagram
    participant G as Guest browser
    participant W as Web app
    participant DB as Database
    participant R as Razorpay

    G->>W: Pay (full or advance)
    W->>DB: hold_slot() then create pending booking
    W->>R: Create Order (amount, booking reference, idempotency)
    R-->>W: order_id
    W-->>G: Open Razorpay Checkout
    G->>R: Pays via UPI / card / net banking
    R-->>G: payment_id + signature
    G->>W: Return to site
    W->>W: Verify signature (HMAC-SHA256)
    W-->>G: "Payment received, confirming…"
    R->>W: Webhook payment.captured / order.paid (signed)
    W->>W: Verify webhook signature, store event ID (ignore duplicates)
    W->>DB: confirm_booking(): record payment, confirm seats, emit booking.confirmed
    DB-->>W: confirmed
    Note over W,DB: Worker sends confirmation email and receipt<br/>(and WhatsApp in Phase 2)
```

### Rules that make it reliable

| Rule | Why |
|---|---|
| **The webhook is the source of truth.** A booking is confirmed only when Razorpay's signed server-to-server webhook confirms capture, not just because the browser says so. | Guests who close the browser mid-payment are still confirmed; tampered browser data cannot confirm a booking. |
| **Idempotency:** every webhook is stored by Razorpay event ID and processed once. | Razorpay may retry; the guest never gets two confirmations and payment is never recorded twice. |
| **Amount verification:** the captured amount and currency must match the order. | Prevents partial-payment manipulation. |
| **Payment captured but hold expired:** the database re-checks capacity. If the seat is still available it confirms; if not, it flags the booking "needs attention", alerts staff and starts an automatic full refund. | No guest pays for a flight that cannot happen. |
| **Reconciliation job:** every hour the worker checks Razorpay for paid orders that have no confirmed booking. | Catches any missed webhook. |
| **Failed payments** leave the booking unconfirmed and release the seat. | Meets the acceptance criterion. |

### Full payment vs advance

- **Full payment:** order amount equals booking total; balance due is zero.
- **Advance:** the advance percentage or fixed amount is configurable per package. The balance due is recorded on the booking, shown in the confirmation and on the admin "collect at venue" list, and marked paid by staff (cash, UPI or card at the desk) with a receipt.

### Refunds

- Initiated by an authorised role from admin, with the amount pre-calculated from the cancellation policy (editable with a reason).
- Executed through the **Razorpay Refunds API** back to the original payment method; status is updated by the `refund.processed` webhook.
- Every refund is audited (who, when, how much, why).

### Confirmation communication

- Email: confirmation with booking code, date, slot, reporting point (with map link), what to bring, weather disclaimer, manage link, and a **GST-compliant receipt** (PDF).
- Reminder emails: 24 hours and on the morning of the flight (timings configurable).
- Phase 2 adds the same messages on WhatsApp using approved templates.

---

## 2.3 Student registration and course management

**Phase 1 (Milestone 3)**

### Course catalogue

Each course (P1, P2, P3, P4, XC, SIV) is configured in admin with:
- Bilingual title, description, outcomes, duration (days) and typical daily schedule.
- **Prerequisites**, e.g. P2 requires P1 completion and P3 requires P2 plus a minimum flight count. These are enforced at application time, either against SKY SHARK records or by uploading an external certificate for review.
- Fees (INR, USD display), deposit amount, inclusions and exclusions.
- The **syllabus checklist** (Section 2.4).

### Batches

A batch is a scheduled run of a course: start and end dates, capacity, location, lead and assisting instructors, and status (open, full, running, completed). The public site shows upcoming batches with remaining seats.

### Registration and admission flow

```mermaid
flowchart LR
    A[Applicant chooses<br/>course and batch] --> F[Application form<br/>personal details, experience,<br/>emergency contact, declarations]
    F --> D[Document upload<br/>ID, photo, medical declaration,<br/>prior certificates]
    D --> P["Pays deposit<br/>(Razorpay)"]
    P --> R{Staff review}
    R -->|approve| E[Enrolment created<br/>student portal account invited]
    R -->|need info| F
    R -->|reject / waitlist| N[Applicant notified<br/>deposit refund rule applied]
    E --> S[Student portal:<br/>schedule, progress, attendance,<br/>payments, certificate]
```

- The application **creates or updates the person record** and links to the CRM lead if one exists, so the lead converts automatically.
- Documents go to **private storage** and are visible only to authorised staff, assigned instructors and the student.
- On approval the student receives a portal invitation (email one-time code login).

### Fees

- Deposit online; remaining fee online (payment link or portal) or recorded manually with a receipt.
- Fee status per enrolment: paid, partially paid or due, with reminders for outstanding balances.

### Student portal

| Section | Content |
|---|---|
| Schedule | Upcoming sessions with time, meeting point and weather status |
| Progress | Syllabus checklist with completed, in-progress and pending items, instructor comments |
| Attendance | Sessions attended, missed and weather-cancelled |
| Payments | Paid, due, receipts |
| Documents | Uploaded documents and their verification status |
| Certificate | Status and PDF download once issued |
| Logbook | *Phase 3:* personal flight log (Section 2.5) |

---

## 2.4 P1, P2, P3, P4, XC and SIV training records

**Phase 1 (Milestone 3):** syllabus, attendance, progress and certificate tracking. Detailed per-flight logging is in Section 2.5.

### Syllabus structure

Each course has an ordered **syllabus** of competencies that SKY SHARK defines in admin. They are grouped into theory, ground handling and flight skills, and each is marked required or optional. Illustrative structure (SKY SHARK supplies the final syllabus):

| Course | Example competencies |
|---|---|
| **P1** | Equipment and pre-flight check, forward and reverse inflation, ground handling, first low hops, basic meteorology and air law theory |
| **P2** | Supervised high flights, controlled turns, approach patterns, landings in a target area, theory exam |
| **P3** | Independent flying in suitable conditions, thermal soaring basics, big ears and speed system, emergency procedures |
| **P4** | Advanced soaring, site assessment, flying in varied conditions, decision-making |
| **XC** | Cross-country planning, thermalling and transitions, navigation and GPS use, retrieve planning |
| **SIV** | Simulation-of-incident manoeuvres over water: asymmetric collapses, spirals, stalls, reserve deployment theory |

### Training records captured

| Record | Captured by | Detail |
|---|---|---|
| **Training sessions** | Manager or instructor | Date, time, type (theory, ground handling, flight), site, instructor, and the linked Go / Caution / No-go decision |
| **Attendance** | Instructor (mobile-friendly screen at the site) | Present, late, absent or weather-cancelled per student per session |
| **Progress** | Instructor | Per syllabus item: not started, in progress or competent, with notes, timestamp and **instructor sign-off** |
| **Assessments** | Instructor | Theory test scores, practical assessment outcome |
| **Certificate** | Manager or Owner | Issued only when **all required items are signed off**, attendance minimum is met and fees are cleared. Numbered PDF, verifiable via a QR code on a public verification page |

### Integrity

- Sign-offs are attributed to the instructor's login and **time-stamped**. Changes after sign-off require a reason and are kept in the tamper-evident audit log.
- A student's progress is visible to them in the portal in real time.
- Reports: batch progress overview, students at risk (low attendance or stalled progress), completions per course and per instructor.

---

## 2.5 Student flight logbook and instructor verification

**Foundation in Phase 1, module in Phase 3 (separately scoped)**

**Delivered in Phase 1:** the reviewed logbook data model; person records with student, pilot and instructor roles; course, batch and session records; take-off and landing sites; weather decision records per session; the instructor role; and the tamper-evident audit log. **Phase 3 adds** the logbook screens, verification workflow and reports below. Because the foundation exists, nothing built in Phase 1 has to be rebuilt.

### Design

```mermaid
flowchart LR
    S[Student logs flight<br/>in portal, mobile-friendly] --> P[Status: Pending verification]
    I[Instructor creates entry<br/>during a training session] --> P
    P --> V{Instructor reviews}
    V -->|verify| OK[Verified, locked,<br/>counted in totals]
    V -->|request change| S
    V -->|reject| X[Rejected with reason]
    OK --> R[Logbook totals and<br/>downloadable PDF report]
```

**Flight entry fields:** date, take-off site, landing site, take-off and landing time, duration (auto-calculated), flight type (training, solo, tandem, XC, SIV), glider used (linked to equipment in Phase 4), conditions (auto-filled from the weather record for that session), linked training session, remarks, and optionally a GPS track (IGC file) upload for XC flights.

**Verification rules:**
- Only the instructor assigned to that session (or a manager) can verify.
- A verified entry is **locked**. Corrections create a new version with a reason; the original is kept in the audit log, so the logbook is tamper-evident.
- Totals (flights, hours, flights per site, flights per course) count **verified entries only**, with pending shown separately.
- Logbook data feeds course prerequisites (e.g. P3 requires N verified flights).

**Outputs:** student logbook view, instructor "pending verification" queue, and a signed PDF logbook extract with a verification QR code. The same model supports **pilot logbooks** for tandem pilots (flights per day and per pilot, linked to bookings flown).

---

## 2.6 Instructor scheduling

**Foundation in Phase 1, module in Phase 3 (separately scoped)**

**Delivered in Phase 1:** instructor profiles and role, batch and session scheduling with an assigned instructor per session, tandem slot capacity tied to pilots on duty, and the reminder engine. **Phase 3 adds** availability calendars, qualifications with expiry tracking, duty allocation and rosters, described below.

### Design

| Capability | How it works |
|---|---|
| **Qualifications and licences** | Each instructor and pilot holds qualifications (e.g. tandem rating, instructor rating, first aid) with issue and expiry dates and uploaded proof. Automatic reminders go out at 60, 30 and 7 days before expiry. Expired qualifications **block** assignment to related duties. |
| **Availability** | Instructors mark available, unavailable and leave days on a calendar (portal or mobile web). |
| **Duty allocation** | Managers assign pilots to tandem slots and instructors to training sessions on a drag-and-drop roster. The system flags conflicts (double assignment, unavailability, missing qualification, duty-hour limits). |
| **Capacity link** | Tandem slot capacity can be derived automatically from the number of qualified pilots on duty, so availability on the website reflects real staffing. |
| **Duty limits** | Configurable maximum flights per pilot per day and rest rules, with warnings when exceeded. |
| **Notifications** | Daily duty roster by email (and WhatsApp in Phase 2), with change alerts. |
| **Reports** | Flights per pilot, hours per instructor, utilisation, upcoming expiries. |

---

## 2.7 CRM and lead tracking

**Phase 1 (basic inbox preview in Milestone 2, full CRM in Milestone 3)**

### Lead capture sources

| Source | How leads arrive |
|---|---|
| Website enquiry forms | Direct into the CRM, with UTM and campaign data |
| AI chat assistant | Lead created with transcript, AI summary and suggested rating |
| Booking abandonment | Started checkout with contact details but did not pay, so a lead is created automatically |
| Instagram and Facebook lead ads | Meta Lead Ads webhook (requires SKY SHARK's Meta Business access) |
| Google Ads lead forms | Google Ads lead form webhook |
| Click-to-WhatsApp links | Tracked links in Phase 1; full WhatsApp conversations captured in Phase 2 |
| Manual entry and CSV import | Phone and walk-in enquiries, existing contact lists |

### Attribution

- First-touch and last-touch **UTM parameters, referrer and landing page** are captured in a cookie when a visitor arrives and stored with the lead and any resulting booking.
- Source categories: Google (organic and ads), Instagram, Facebook, WhatsApp, website direct, referral, walk-in, manual.

### De-duplication

Incoming leads are matched to existing people by **normalised phone number (E.164)** and **email**. A returning enquirer updates their existing record and timeline instead of creating a duplicate. Potential duplicates (similar names) are flagged for staff to merge.

### Pipeline

`New → Contacted → Interested → Follow-up → Quote Sent → Booked/Enrolled` or `Lost` (with a reason)

- Kanban board and list view with filters (source, interest, assignee, stage, rating, date).
- **Assignment** manually or by rule (round-robin, by interest: courses to the training coordinator, tandem to sales).
- **Activity timeline:** notes, calls, emails, stage changes, AI summaries and, in Phase 2, WhatsApp messages.
- **Tasks and reminders:** due-dated follow-ups, an overdue list, and an automatic task for leads with no response within a configurable time.
- **One-click conversion** to a tandem booking or course application, pre-filled from the lead. The lead moves to Booked/Enrolled automatically when payment completes.
- **Lead rating** (hot/warm/cold) by configurable rules (e.g. date within 7 days and group of 3+ is hot), with AI suggestions that staff can override.

### CRM analytics

Leads by source and period, conversion rate by source and by staff member, average time to first contact, pipeline value, lost reasons, and revenue attributed to each source.

---

## 2.8 WhatsApp integration and AI automation

**AI assistants: Phase 1 (Milestone 3). WhatsApp: Phase 2.**

### Part A: AI layer (shared by website, admin and WhatsApp)

```mermaid
flowchart TB
    Q[User message] --> G1[Input guardrails<br/>rate limit, abuse filter,<br/>language detection]
    G1 --> RT[Retrieve approved knowledge<br/>pgvector semantic search]
    G1 --> TL[Permission-aware tools<br/>availability, lead capture,<br/>bookings, payments, reports]
    RT --> LLM[AI model<br/>Claude via provider interface]
    TL --> LLM
    LLM --> G2[Output guardrails<br/>no safety, medical, refund decisions,<br/>prices only from knowledge base]
    G2 --> A[Answer streamed to user]
    G2 -->|low confidence or sensitive| H[Escalate to staff<br/>CRM task + email]
    A --> L[(Conversation log, tokens,<br/>feedback, audit)]
```

**Knowledge base:** published CMS content (packages, prices, courses, FAQs, policies, travel guidance) is **indexed automatically** whenever it is published. Staff can add extra documents and FAQs in the knowledge-base manager; changes re-index within minutes.

**AI customer assistant (website, and WhatsApp in Phase 2):**
- Answers in English and Hindi (and Hinglish) **only from approved content**, and says when it does not know.
- Shares live availability and the booking link; **never takes payment or confirms bookings in chat**.
- Captures name, contact, group size, preferred dates and interest, then creates or updates the CRM lead with transcript, summary and suggested rating.
- **Escalates to a human** on request, complaints, refund disputes, weather, safety or medical questions, or low confidence, creating an assigned CRM task with the conversation attached.

**AI internal assistant (admin, text and voice):**
- Questions such as "How many tandem bookings tomorrow?", "Which leads haven't been contacted?" or "What's pending in payments?" are answered through **read-only tools** that run with the signed-in user's permissions, so the figures match the dashboard.
- Daily (7:00 IST) and weekly summaries in the dashboard and by email.
- **Missed-lead follow-up:** finds unanswered leads, drafts messages and creates tasks. **Staff approve before anything is sent.**

**Guardrails and controls:**

| Control | Detail |
|---|---|
| Hard limits | Never makes weather, flight-safety, medical-fitness or refund decisions; never confirms bookings or moves money |
| Data minimisation | Identity documents and sensitive uploads are never sent to the model; personal data in prompts is limited to what the task needs |
| Budgets | Monthly token budget, per-feature limits, per-visitor and per-user rate limits, alerts at 80% |
| Kill switch | Instant on/off per assistant and per channel from admin |
| Quality loop | Thumbs up/down, unanswered-question report, handover rate, conversation review |
| Acceptance | At least 90% correct-or-escalated on the agreed 50-question English/Hindi test set; every unsafe prompt declined or escalated |
| Provider independence | The model sits behind an interface; switching provider or model is a configuration change |

### Part B: WhatsApp integration (Phase 2)

**Connection:** SKY SHARK's number on the **official WhatsApp Business Platform (Meta Cloud API)**, owned by SKY SHARK's Meta Business account. An authorised provider can be used instead if preferred.

```mermaid
sequenceDiagram
    participant C as Customer (WhatsApp)
    participant M as Meta Cloud API
    participant W as Web app (webhook)
    participant DB as Database
    participant K as Worker
    participant S as Staff inbox

    C->>M: Hi, tandem price for 2 people on Saturday?
    M->>W: Webhook (signed X-Hub-Signature-256)
    W->>W: Verify signature, store message ID (dedupe)
    W->>DB: Match person by phone → create/update lead → save message
    W-->>M: 200 OK (fast)
    DB->>K: event message.received
    alt Automation and AI on, no staff takeover
        K->>K: Menu / keyword / AI assistant (same knowledge base and guardrails)
        K->>M: Reply (free-form, within 24-hour window)
        M->>C: Answer + booking link
    else Staff has taken over or escalation
        K->>S: Assign conversation, notify staff
        S->>M: Staff replies from the CRM inbox
    end
    M->>W: Status webhooks (sent, delivered, read, failed)
```

**Capabilities:**

| Capability | Detail |
|---|---|
| **Shared inbox in the CRM** | WhatsApp history appears on the lead or contact timeline; assign, reply, take over from automation or AI, pause and resume automation per conversation |
| **Lead linking** | Phone numbers normalised to E.164 and matched to existing people, so there are no duplicates |
| **Menu + AI** | Structured menu (Tandem / Courses / Stay & Travel / Talk to us), keyword FAQs, and the AI assistant for free-text questions |
| **Acknowledgements** | Instant acknowledgement for new enquiries; an out-of-hours message with expected response time |
| **Follow-up sequences** | Configurable (e.g. 24 hours, 2 days, 5 days) with separate tandem and training flows; **stop automatically** when the lead books, enrols, is lost or opts out |
| **Notifications** | Booking confirmation, payment receipt, balance reminder, pre-flight reminder, reschedule and cancellation, weather delay or cancellation with options, admission, batch reminders, attendance, completion and certificate |
| **Templates** | Managed in admin, submitted to Meta for approval, with variables (name, date, slot, link) in English and Hindi |
| **Compliance** | Opt-in recorded with source and time; "STOP" opt-out honoured immediately; business-initiated messages only via approved templates; the 24-hour customer-service window is respected automatically |
| **Controls** | Workflow on/off switches, interval settings, activity log of every automated message and outcome |

**Dependencies (outside the developer's control):** Meta business verification, display-name approval, phone-number registration and template approvals. Development and testing proceed on a Meta test number in the meantime.

---

## 2.9 Admin dashboard and business analytics

**Phase 1 (Milestones 2–3)**

### Home dashboard (role-aware, live)

| Widget | Shows |
|---|---|
| Today | Flights scheduled per slot, pilots on duty, weather status (Go / Caution / No-go), check-in progress |
| Upcoming | Next 7 days of bookings and course sessions, capacity utilisation |
| Leads | New leads today, uncontacted leads, overdue follow-ups, hot leads |
| Payments | Collected today and this month, pending balances to collect at the venue, failed payments, refunds pending |
| Courses | Running batches, applications awaiting review, students with low attendance |
| Weather | Current and next 12 hours for take-off and landing, with the latest decision and who made it |
| AI | Daily summary, escalations waiting, AI usage against budget |

The dashboard updates live (Supabase Realtime) when bookings, payments or leads arrive.

### Reports

| Report | Key figures | Filters |
|---|---|---|
| **Revenue** | Gross, refunds, net; online vs at-venue; tandem vs courses vs add-ons; average booking value | Date range, package, course, location, payment method |
| **Bookings** | Bookings, passengers, cancellations, no-shows, weather cancellations, lead time, utilisation by slot | Date range, package, source |
| **Courses** | Applications, approvals, enrolments, completions, revenue per course and batch, fee collection | Course, batch, instructor |
| **CRM and marketing** | Leads by source, conversion by source and staff, time to first contact, revenue per source, lost reasons | Date range, source, campaign, staff |
| **Operations** | Days and slots flown vs held vs cancelled, Go / Caution / No-go history | Date range, site |
| **Period comparison** | This period vs previous period or same period last year for all key figures | Any |

Every report has a **CSV export**, and figures are reconciled against test data at acceptance. Reports are built on database views, so the dashboard, CSV exports and the AI internal assistant all use the **same numbers**.

### Admin operations

- Full management of bookings, slots, packages, pricing, courses, batches, students, leads, content, staff and roles.
- **Activity log** of important actions (who changed what and when).
- Global search across people, bookings and leads by name, phone, email or booking code.
- Mobile-friendly admin for instructors and staff at the take-off site.

---

# Part 3: Delivery, Quality and Handover

### Testing strategy

| Level | Coverage |
|---|---|
| Unit tests | Pricing, cancellation refunds, availability maths, permission checks, lead de-duplication, follow-up sequencing |
| Database tests | Concurrency (simultaneous last-seat checkout), Row-Level Security per role, migration up and down |
| Integration tests | Razorpay test-mode payments and webhooks, email delivery, Meta test-number messaging, weather API |
| End-to-end tests | Booking and payment, application to certificate, lead to booking, admin roles (automated browser tests) |
| AI evaluation | Agreed 50-question customer test set and 25-question internal test set, re-run after every knowledge-base or prompt change |
| Acceptance | Written checklist per milestone, tested by SKY SHARK on staging within the 10-business-day review period |

### Documentation delivered

Architecture overview (this document), entity-relationship diagram and data dictionary, API reference (OpenAPI), environment setup guide, deployment guide, operations runbook, backup and restore guide, admin manual, AI assistant guide (knowledge base, guardrails, thresholds, tuning), and a recorded admin training session.

### Ownership and handover

- Code in SKY SHARK's GitHub organisation from day one; all cloud and service accounts owned by SKY SHARK.
- Secrets rotated at handover; no dependency on the developer's personal accounts.
- **Independence test:** before final acceptance, SKY SHARK (or a nominated developer) deploys a small change and restores a backup using only the documentation and SKY SHARK's accounts.

### Delivery timeline (summary)

| Milestone | Weeks | Key deliverables |
|---|---|---|
| Kickoff | Before week 1 | Accounts created in SKY SHARK's name, staging live, architecture walkthrough |
| Phase 1 – M1 | 1–2 | Database foundation and approved data model, login and roles, bilingual website, CMS, SEO |
| Phase 1 – M2 | 3–5 | Booking, availability, Razorpay (test mode), refunds and rescheduling, emails, weather dashboard and holds, CRM inbox preview |
| Phase 1 – M3 | 6–11 | Students and courses, full CRM, analytics, production launch (around week 8), AI assistants and AI launch (around week 11) |
| Phase 2 – M1 | 12 | WhatsApp connection, webhooks, contact linking, inbox |
| Phase 2 – M2 | 13–14 | Acknowledgements, follow-ups, menu and AI on WhatsApp, notifications, controls, handover |
| Phase 3+ | Separately scoped | Flight logbooks, instructor scheduling, equipment, finance, multi-location |

---

*Prepared by Vishu Pratap for SKY SHARK Aero School. Third-party prices are indicative and are confirmed with each provider at account setup. Final operational rules (syllabus, policies, Go / Caution / No-go criteria) are supplied and approved by SKY SHARK.*
