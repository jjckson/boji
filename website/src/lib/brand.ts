// Shared by the landing page, story, film description and localized metadata.
export function brand(zh: boolean) {
  return zh
    ? {
        first: '记录训练，是第一步。',
        next: '让你的 AI 参与训练，',
        into: '是',
        emphasis: '下一步',
        period: '。',
        intro: '连接常用 AI，同步训练记录，调整由你确认。',
        hook: ['聊完不用抄，', '练完不用截图。'],
        question: '当 AI 从一个提供建议的聊天助手，变成一个能够持续参与训练的协作者时，健身软件应该长什么样？',
        signature: '为你，也为你的 AI 而生。',
      }
    : {
        first: 'Logging your workouts was the first step.',
        next: 'Bringing your AI ',
        into: 'into them is ',
        emphasis: 'the next',
        period: '.',
        intro: 'Connect your AI. Sync your workouts. Approve every change.',
        hook: ['No copying plans. ', 'No sharing screenshots.'],
        question: 'When AI goes from offering advice in a chat to being your training partner, what should a fitness app look like?',
        signature: 'Built for you and your AI.',
      };
}
