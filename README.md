# Jeff's Pair Programmer Workspace

A collaborative development environment for pair programming projects with integrated documentation, issue tracking, and project scaffolding.

## 🚀 Getting Started

```bash
# Install dependencies
npm install

# Start development
npm run dev

# Run tests
npm test

# Lint code
npm run lint
```

## 📁 Project Structure

```
jeff_pair_programmer/
├── src/
│   ├── components/     # Reusable UI components
│   ├── hooks/          # Custom React hooks
│   ├── utils/          # Utility functions
│   └── index.js        # Application entry point
├── tests/             # Test files
├── config/            # Configuration files
├── docs/              # 📚 Documentation
│   ├── prd/           # Product Requirement Documents
│   ├── issues/        # Issue tracking
│   ├── architecture/  # System design
│   └── api/           # API documentation
├── scripts/           # Build and utility scripts
└── package.json       # Project configuration
```

## 📚 Documentation

### Product Requirements

Browse [PRDs](./docs/prd/) for product specifications and requirements.

**Current PRDs:**
- [PRD 001: Pair Programming Workspace](./docs/prd/001-pair-programming-workspace.md)
- [PRD 002: Repository Remediation — "Make It Work"](./docs/prd/002-repository-remediation.md) *(Draft)*

### Issue Tracking

View and create issues in [docs/issues/](./docs/issues/) — start with the
[issue index](./docs/issues/README.md).

**Open:**
- [ISS-011: Decide what `src/` is for](./docs/issues/011-decide-fate-of-src-workspace.md) (P1, blocks ISS-008/009)
- [ISS-010: No git history, unverified CI, dead doc links](./docs/issues/010-repo-hygiene-and-ci.md) (P1)
- [ISS-008: JS workspace cannot install, test, lint or build](./docs/issues/008-js-workspace-toolchain-broken.md) (P0)
- [ISS-009: Vacuous JS test; `debounce`/`throttle` lose `this`](./docs/issues/009-vacuous-test-and-this-binding.md) (P1)
- [ISS-001: Implement Scaffolder Skill](./docs/issues/001-need-scaffolder-skill.md) (P1)

**Resolved** (neovim-pair-agent remediation): ISS-002 … ISS-007 — see the
[index](./docs/issues/README.md#resolved--neovim-pair-agent-remediation).

### Templates

- [PRD Template](./docs/prd/prd-template.md)
- [Issue Template](./docs/issues/issue-template.md)

### More Documentation

- [Architecture](./docs/architecture/)
- [API Documentation](./docs/api/)

## 🛠️ Scripts

| Script | Description |
|--------|-------------|
| `npm run dev` | Start development server |
| `npm test` | Run tests with coverage |
| `npm run lint` | Lint and format code |
| `npm run build` | Build for production |
| `npm start` | Start production server |

## 📝 Templates

### Creating a New PRD

Use the [PRD Template](./docs/prd/prd-template.md) for all product requirements.

**PRD Sections:**
- Executive Summary
- Problem Statement
- Goals & Objectives
- Target Audience
- Scope
- Functional Requirements
- Technical Considerations
- Timeline

### Creating an Issue

Use the [Issue Template](./docs/issues/issue-template.md) for bug reports and feature requests.

**Issue Types:**
- Bug
- Feature
- Technical Debt
- Documentation
- Security

## 🎯 Scaffolder Skill

Create projects quickly with the Scaffolder skill:

```bash
# Load the skill
/skill:scaffolder

# Commands:
/skill:scaffolder create --type <type> --name <project-name>
/skill:scaffolder add-file <path> <content>
/skill:scaffolder create-dir <path>
```

**Available Template Types:**
- `web-app` - React/Vue/Angular starter
- `api-service` - Node.js/Python API backend
- `cli-tool` - Command-line application
- `data-project` - Data science project
- `machine-learning` - ML project

## 📄 License

MIT License - See [LICENSE](./LICENSE) for details.

## 👥 Team

**Developers:**
- Jeff - Project Owner

---

## Revision History

| Version | Date | Author | Changes |
|---------|------|--------|---------|
| 1.0.0 | 2024-01-15 | Jeff | Initial project structure and documentation |
