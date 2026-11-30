CREATE TABLE IF NOT EXISTS responses (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  survey_id TEXT NOT NULL,
  install_id TEXT NOT NULL,
  answers TEXT NOT NULL,
  app_version TEXT NOT NULL,
  platform TEXT NOT NULL,
  created_at TEXT NOT NULL,
  UNIQUE (survey_id, install_id)
);
CREATE INDEX IF NOT EXISTS responses_survey ON responses (survey_id, created_at);

DROP VIEW IF EXISTS responses_clean;
CREATE VIEW responses_clean AS
SELECT
  substr(datetime(created_at, '+5 hours'), 6, 11) AS time,
  CASE json_extract(answers, '$.stance')
    WHEN 'support' THEN 'Fine with it'
    WHEN 'optional_only' THEN 'Only if optional'
    WHEN 'opposed' THEN 'Would rather not'
    WHEN 'no_opinion' THEN 'No opinion'
    ELSE json_extract(answers, '$.stance')
  END AS stance,
  platform AS os,
  COALESCE(json_extract(answers, '$.comment'), '') AS comment,
  survey_id AS survey
FROM responses
ORDER BY created_at;
