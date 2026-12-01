---
name: template-skill
description: >-
  Example skill for this repository. Use it as the checklist when adding a
  skill under skills/<skill-name>/ with a SKILL.md file.
---

# Template Skill

Copy `skills/template-skill/` to `skills/<skill-name>/` and replace this file.
The installer copies each skill directory into the current project's
`.agents/skills/<skill-name>/`.

## Layout

```text
skills/<skill-name>/
├── SKILL.md          # required: frontmatter plus the workflow
├── scripts/          # optional helpers
├── references/       # optional longer notes
└── examples/         # optional samples
```

## Authoring

1. Set `name` to the directory name.
2. Write `description` so an agent can tell when the skill applies. Say what it does and when to use it.
3. Keep `SKILL.md` to the steps the agent should follow. Put long reference material in `references/` and link to it.
